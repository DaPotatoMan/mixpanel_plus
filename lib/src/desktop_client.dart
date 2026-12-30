import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart';
import 'package:http/retry.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:synchronized/synchronized.dart';
import 'package:uuid/uuid.dart';

typedef Json = Map<String, dynamic>;

enum _UploadResult {
  accepted,

  /// Mixpanel refused the data, so sending it again can't succeed.
  rejected,

  /// Mixpanel couldn't be reached or was busy, so the data is worth resending.
  failed,
}

/// Mixpanel client for platforms without a native SDK, built on the HTTP API.
///
/// Data is saved to disk, then uploaded in batches every [uploadInterval].
/// Anything that can't be delivered stays queued, including across restarts.
///
/// Methods change state synchronously, so calls take effect in order even when
/// they aren't awaited. The returned futures complete once the change is saved.
class DesktopClient {
  DesktopClient._({
    required this.token,
    required this.serverUrl,
    required this.uploadInterval,
    required SharedPreferences? prefs,
    required Client client,
  }) : _prefs = prefs,
       _http = RetryClient(
         client,
         retries: 2,
         when: (response) => response.statusCode == 429 || response.statusCode >= 500,
         // Mixpanel asks for a backoff that starts at 2s, with jitter.
         delay: (attempt) => Duration(seconds: 2 << attempt, milliseconds: Random().nextInt(1000)),
       );

  /// Creates a client with the state saved by the last run.
  static Future<DesktopClient> load({
    required String token,
    required String serverUrl,
    Duration uploadInterval = const Duration(seconds: 60),
    bool optOutByDefault = false,
    Client? client,
  }) async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (error) {
      debugPrint('Mixpanel: storage is unavailable, events are kept in memory only: $error');
    }

    final instance =
        DesktopClient._(
            token: token,
            serverUrl: serverUrl,
            uploadInterval: uploadInterval,
            prefs: prefs,
            client: client ?? Client(),
          )
          .._restore()
          .._optedOut ??= optOutByDefault;
    await instance._save();

    // Don't wait for the timer, or an app that is only ever open briefly would
    // never upload anything.
    if (instance._hasPending) unawaited(instance.flush());
    return instance;
  }

  static const maxBatchSize = 50;

  /// Oldest entries are dropped beyond this, so a long offline period can't
  /// grow storage forever. Applies to each kind of data separately.
  static const maxQueueSize = 1000;

  static const _requestTimeout = Duration(seconds: 30);
  static const _uuid = Uuid();

  final String token;
  final Duration uploadInterval;
  final SharedPreferences? _prefs;
  final Client _http;

  String serverUrl;
  bool loggingEnabled = false;
  bool useIpForGeolocation = true;
  int _batchSize = maxBatchSize;
  int get batchSize => _batchSize;
  set batchSize(int value) => _batchSize = value.clamp(1, maxBatchSize);

  // Saved state.
  String _deviceId = _uuid.v4();
  String? _userId;
  bool? _optedOut;
  final Json _superProperties = {};

  /// Start times from [timeEvent], in milliseconds since epoch.
  final Json _timedEvents = {};

  /// Profile updates made before [identify], when it isn't known yet whose
  /// profile they belong to.
  final List<Json> _heldPeopleUpdates = [];

  /// Data waiting to be uploaded, by API endpoint.
  final Map<String, List<Json>> _queues = {'track': [], 'engage': [], 'groups': []};

  Future<void>? _pendingSave;
  Timer? _uploadTimer;
  final _storageLock = Lock();
  final _uploadLock = Lock();

  String get _storageKey => 'mixpanel.$token';
  bool get _hasPending => _queues.values.any((queue) => queue.isNotEmpty);
  int get _now => DateTime.now().millisecondsSinceEpoch;

  bool get hasOptedOut => _optedOut ?? false;
  String get distinctId => _userId ?? '\$device:$_deviceId';
  Json get superProperties => {..._superProperties};

  /// Queues an event.
  Future<void> track(String event, [Json? properties]) async {
    if (hasOptedOut) return;

    final eventProperties = _toJson(properties);
    final now = _now;
    final startedAt = _timedEvents.remove(event) as int?;
    _enqueue('track', {
      'event': event,
      'properties': {
        'mp_lib': 'flutter',
        r'$os': defaultTargetPlatform == TargetPlatform.windows ? 'Windows' : 'Linux',
        // Lets Mixpanel discard duplicates when a batch is sent twice.
        r'$insert_id': _uuid.v4(),
        'token': token,
        'time': now,
        'distinct_id': distinctId,
        r'$device_id': _deviceId,
        r'$user_id': ?_userId,
        if (startedAt != null) r'$duration': (now - startedAt) / 1000,
        ..._superProperties,
        ...eventProperties,
      },
    });
    await _save();
  }

  /// Makes [id] the current user, and links their anonymous activity to them.
  Future<void> identify(String id) async {
    if (hasOptedOut || id == _userId) return;

    final previousId = distinctId;
    _userId = id;
    unawaited(track(r'$identify', {r'$anon_distinct_id': previousId}));

    for (final update in _heldPeopleUpdates) {
      _enqueue('engage', {...update, ..._profileOwner});
    }
    _heldPeopleUpdates.clear();
    await _save();
  }

  /// Queues a profile update, e.g. `{r'$set': {'plan': 'pro'}}`.
  Future<void> updatePeople(Json operation) async {
    if (hasOptedOut) return;

    final update = {r'$token': token, r'$time': _now, ..._toJson(operation)};
    if (_userId == null) {
      _addCapped(_heldPeopleUpdates, update);
    } else {
      _enqueue('engage', {...update, ..._profileOwner});
    }
    await _save();
  }

  Json get _profileOwner => {r'$distinct_id': distinctId, r'$user_id': _userId, r'$device_id': _deviceId};

  /// Queues an update of a group's profile.
  Future<void> updateGroup(String groupKey, dynamic groupId, Json operation) async {
    if (hasOptedOut) return;

    _enqueue('groups', {
      r'$token': token,
      r'$time': _now,
      ..._toJson({r'$group_key': groupKey, r'$group_id': groupId, ...operation}),
    });
    await _save();
  }

  Future<void> registerSuperProperties(Json properties) async {
    _superProperties.addAll(_toJson(properties));
    await _save();
  }

  Future<void> registerSuperPropertiesOnce(Json properties) async {
    _toJson(properties).forEach((key, value) => _superProperties.putIfAbsent(key, () => value));
    await _save();
  }

  Future<void> unregisterSuperProperty(String name) async {
    _superProperties.remove(name);
    await _save();
  }

  Future<void> clearSuperProperties() async {
    _superProperties.clear();
    await _save();
  }

  Future<void> timeEvent(String event) async {
    if (hasOptedOut) return;
    _timedEvents[event] = _now;
    await _save();
  }

  /// Seconds since [timeEvent] was called for [event], or 0 if it wasn't.
  double elapsedTime(String event) {
    final startedAt = _timedEvents[event] as int?;
    return startedAt == null ? 0 : (_now - startedAt) / 1000;
  }

  /// Forgets the user. Queued data is still uploaded, since it already carries
  /// the identity it was recorded with.
  Future<void> reset() async {
    _forgetUser();
    await _save();
  }

  /// Forgets the user, deletes all queued data and stops recording.
  Future<void> optOut() async {
    _forgetUser();
    for (final queue in _queues.values) {
      queue.clear();
    }
    _optedOut = true;
    await _save();
  }

  Future<void> optIn() async {
    _optedOut = false;
    await track(r'$opt_in');
  }

  void _forgetUser() {
    _deviceId = _uuid.v4();
    _userId = null;
    _superProperties.clear();
    _timedEvents.clear();
    _heldPeopleUpdates.clear();
  }

  /// Uploads everything that is queued. Data that can't be delivered is kept.
  Future<void> flush() async {
    await _uploadLock.synchronized(() async {
      _uploadTimer?.cancel();
      _uploadTimer = null;

      for (final MapEntry(key: endpoint, value: queue) in _queues.entries) {
        if (!await _upload(endpoint, queue)) break;
      }
    });
    _scheduleUpload();
  }

  void _enqueue(String endpoint, Json data) {
    _addCapped(_queues[endpoint]!, data);
    _scheduleUpload();
  }

  void _addCapped(List<Json> list, Json data) {
    list.add(data);
    if (list.length > maxQueueSize) list.removeRange(0, list.length - maxQueueSize);
  }

  void _scheduleUpload() {
    if (_hasPending) _uploadTimer ??= Timer(uploadInterval, () => unawaited(flush()));
  }

  /// Returns `false` if Mixpanel is unavailable and [queue] still has data.
  Future<bool> _upload(String endpoint, List<Json> queue) async {
    var batchSize = _batchSize;

    while (queue.isNotEmpty) {
      final batch = queue.take(batchSize).toList();
      final result = await _post(endpoint, batch);

      if (result == .failed) return false;
      if (result == .rejected && batch.length > 1) {
        // Narrow it down, so one bad entry doesn't take valid ones with it.
        batchSize = batch.length ~/ 2;
        continue;
      }
      if (result == .rejected) {
        _log('dropped a rejected "$endpoint" entry');
        batchSize = _batchSize;
      }

      // The queue may have changed during the request, so don't rely on position.
      final done = Set<Json>.identity()..addAll(batch);
      queue.removeWhere(done.contains);
      await _save();
    }
    return true;
  }

  Future<_UploadResult> _post(String endpoint, List<Json> batch) async {
    try {
      final response = await _http
          .post(
            Uri.parse('$serverUrl/$endpoint/?verbose=1&ip=${useIpForGeolocation ? 1 : 0}'),
            body: {'data': base64Encode(utf8.encode(jsonEncode(batch)))},
          )
          .timeout(_requestTimeout);

      final result = switch (response.statusCode) {
        200 => switch (jsonDecode(response.body)) {
          {'status': 1} => _UploadResult.accepted,
          {'status': 0} => _UploadResult.rejected,
          _ => _UploadResult.failed,
        },
        400 || 413 => _UploadResult.rejected,
        _ => _UploadResult.failed,
      };
      _log('"$endpoint" upload of ${batch.length} ${result.name} (${response.statusCode}): ${response.body}');
      return result;
    } catch (error) {
      _log('"$endpoint" upload failed: $error');
      return .failed;
    }
  }

  void _restore() {
    try {
      final saved = _prefs?.getString(_storageKey);
      if (saved == null) return;

      final state = jsonDecode(saved) as Json;
      List<Json> list(dynamic value) => (value as List<dynamic>).cast<Json>().toList();

      _deviceId = state['deviceId'] as String;
      _userId = state['userId'] as String?;
      _optedOut = state['optedOut'] as bool;
      _superProperties.addAll(state['superProperties'] as Json);
      _timedEvents.addAll(state['timedEvents'] as Json);
      _heldPeopleUpdates.addAll(list(state['heldPeopleUpdates']));
      final queues = state['queues'] as Json;
      for (final MapEntry(key: endpoint, value: queue) in _queues.entries) {
        queue.addAll(list(queues[endpoint]));
      }
    } catch (error) {
      debugPrint('Mixpanel: could not read saved data: $error');
    }
  }

  /// Saves the current state. Calls made in a burst share one write, and
  /// writes never overlap.
  Future<void> _save() => _pendingSave ??= Future.microtask(
    () => _storageLock.synchronized(() async {
      _pendingSave = null; // Later changes need a write of their own.
      try {
        await _prefs?.setString(
          _storageKey,
          jsonEncode({
            'deviceId': _deviceId,
            'userId': _userId,
            'optedOut': hasOptedOut,
            'superProperties': _superProperties,
            'timedEvents': _timedEvents,
            'heldPeopleUpdates': _heldPeopleUpdates,
            'queues': _queues,
          }),
        );
      } catch (error) {
        _log('could not save data: $error');
      }
    }),
  );

  void _log(String message) {
    if (loggingEnabled) debugPrint('Mixpanel: $message');
  }

  /// Copies [data], so later changes by the caller have no effect. Throws here
  /// if a value can't be sent, rather than when the whole queue is saved.
  static Json _toJson(Json? data) =>
      jsonDecode(
            jsonEncode(
              data ?? const <String, dynamic>{},
              toEncodable: (value) => switch (value) {
                // Mixpanel's date format: UTC, without fractions or a suffix.
                DateTime() => value.toUtc().toIso8601String().substring(0, 19),
                Uri() => value.toString(),
                _ => throw JsonUnsupportedObjectError(value),
              },
            ),
          )
          as Json;
}
