import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:http/http.dart';
import 'package:http/retry.dart';
import 'package:path_provider/path_provider.dart';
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
    required Client client,
  }) : _http = RetryClient(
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
    final instance = DesktopClient._(
      token: token,
      serverUrl: serverUrl,
      uploadInterval: uploadInterval,
      client: client ?? Client(),
    );
    try {
      final box = instance._box = await instance._openBox();
      instance._restore(box);
    } catch (error) {
      // Another running copy of the app has the file locked, for example.
      debugPrint('Mixpanel: storage is unavailable, events are kept in memory only: $error');
    }
    instance._optedOut ??= optOutByDefault;
    await instance._saveState();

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

  /// The box key of everything that is saved but not queued.
  static const _stateKey = 'state';

  final String token;
  final Duration uploadInterval;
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

  /// Data waiting to be uploaded, by API endpoint. Each entry has its own key
  /// in the box, and keys only grow, so they also give the order.
  final Map<String, Map<int, Json>> _queues = {'track': {}, 'engage': {}, 'groups': {}};
  int _nextKey = 0;

  /// `null` when storage is unavailable. Everything is then kept in memory only.
  Box<String>? _box;

  /// The box keys whose entries changed since the last save.
  final _unsaved = <Object>{};

  /// Whether the box may have missed changes, so the next save compares all of it.
  bool _outOfSync = false;

  Future<void>? _pendingSave;
  Timer? _uploadTimer;
  final _storageLock = Lock();
  final _uploadLock = Lock();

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
    if (startedAt != null) _unsaved.add(_stateKey);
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
    await _saveState();
  }

  /// Queues a profile update, e.g. `{r'$set': {'plan': 'pro'}}`.
  Future<void> updatePeople(Json operation) async {
    if (hasOptedOut) return;

    final update = {r'$token': token, r'$time': _now, ..._toJson(operation)};
    if (_userId == null) {
      _heldPeopleUpdates.add(update);
      if (_heldPeopleUpdates.length > maxQueueSize) _heldPeopleUpdates.removeAt(0);
      await _saveState();
    } else {
      _enqueue('engage', {...update, ..._profileOwner});
      await _save();
    }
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
    await _saveState();
  }

  Future<void> registerSuperPropertiesOnce(Json properties) async {
    _toJson(properties).forEach((key, value) => _superProperties.putIfAbsent(key, () => value));
    await _saveState();
  }

  Future<void> unregisterSuperProperty(String name) async {
    _superProperties.remove(name);
    await _saveState();
  }

  Future<void> clearSuperProperties() async {
    _superProperties.clear();
    await _saveState();
  }

  Future<void> timeEvent(String event) async {
    if (hasOptedOut) return;
    _timedEvents[event] = _now;
    await _saveState();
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
    await _saveState();
  }

  /// Forgets the user, deletes all queued data and stops recording.
  Future<void> optOut() async {
    _forgetUser();
    for (final queue in _queues.values) {
      _remove(queue, queue.keys.toList());
    }
    _optedOut = true;
    await _saveState();
  }

  Future<void> optIn() async {
    _optedOut = false;
    _unsaved.add(_stateKey);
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
    final queue = _queues[endpoint]!;
    queue[_nextKey] = data;
    _unsaved.add(_nextKey++);
    if (queue.length > maxQueueSize) _remove(queue, [queue.keys.first]);
    _scheduleUpload();
  }

  void _remove(Map<int, Json> queue, List<int> keys) {
    keys.forEach(queue.remove);
    _unsaved.addAll(keys);
  }

  void _scheduleUpload() {
    if (_hasPending) _uploadTimer ??= Timer(uploadInterval, () => unawaited(flush()));
  }

  /// Returns `false` if Mixpanel is unavailable and [queue] still has data.
  Future<bool> _upload(String endpoint, Map<int, Json> queue) async {
    var batchSize = _batchSize;

    while (queue.isNotEmpty) {
      final keys = queue.keys.take(batchSize).toList();
      final result = await _post(endpoint, [for (final key in keys) queue[key]!]);

      if (result == .failed) return false;
      if (result == .rejected && keys.length > 1) {
        // Narrow it down, so one bad entry doesn't take valid ones with it.
        batchSize = keys.length ~/ 2;
        continue;
      }
      if (result == .rejected) {
        _log('dropped a rejected "$endpoint" entry');
        batchSize = _batchSize;
      }

      // The queue may have changed during the request, so don't rely on position.
      _remove(queue, keys);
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

  /// One box per token. The path is passed here and not to `Hive.init`, which
  /// is left to the app in case it uses Hive too.
  Future<Box<String>> _openBox() async {
    final name = 'mixpanel_$token';
    final path = (await getApplicationSupportDirectory()).path;
    try {
      return await Hive.openBox(name, path: path);
    } on HiveError catch (error) {
      // Hive repairs a damaged file itself, unless the damage is at the very
      // start. Nothing can be read then, so start again with an empty file.
      debugPrint('Mixpanel: could not read saved data: $error');
      await Hive.deleteBoxFromDisk(name, path: path);
      return Hive.openBox(name, path: path);
    }
  }

  void _restore(Box<String> box) {
    try {
      // Number keys come first and in order, so each queue is filled in the
      // order it was saved in.
      for (final MapEntry(:key, :value) in box.toMap().entries) {
        final saved = jsonDecode(value) as Json;
        if (key is int) {
          _queues[saved['endpoint']]![key] = saved['data'] as Json;
          _nextKey = key + 1;
        } else if (key == _stateKey) {
          _deviceId = saved['deviceId'] as String;
          _userId = saved['userId'] as String?;
          _optedOut = saved['optedOut'] as bool;
          _superProperties.addAll(saved['superProperties'] as Json);
          _timedEvents.addAll(saved['timedEvents'] as Json);
          _heldPeopleUpdates.addAll((saved['heldPeopleUpdates'] as List<dynamic>).cast());
        }
      }
    } catch (error) {
      debugPrint('Mixpanel: could not read saved data: $error');
      _outOfSync = true; // Removes what couldn't be read.
    }
  }

  /// What the box should hold for [key], or `null` if that entry is gone.
  ///
  /// Values are JSON text, because Hive would return a map as
  /// `Map<dynamic, dynamic>`.
  String? _encode(Object key) {
    if (key == _stateKey) {
      return jsonEncode({
        'deviceId': _deviceId,
        'userId': _userId,
        'optedOut': hasOptedOut,
        'superProperties': _superProperties,
        'timedEvents': _timedEvents,
        'heldPeopleUpdates': _heldPeopleUpdates,
      });
    }
    for (final MapEntry(key: endpoint, value: queue) in _queues.entries) {
      if (queue[key] case final data?) return jsonEncode({'endpoint': endpoint, 'data': data});
    }
    return null;
  }

  /// Like [_save], after a change to anything other than the queues.
  Future<void> _saveState() {
    _unsaved.add(_stateKey);
    return _save();
  }

  /// Writes the entries that changed since the last save, however many are
  /// queued. Calls made in a burst share one write, and writes never overlap.
  Future<void> _save() => _pendingSave ??= Future.microtask(
    () => _storageLock.synchronized(() async {
      _pendingSave = null; // Later changes need a write of their own.
      var keys = {..._unsaved};
      _unsaved.clear();
      if (_box == null) return;

      try {
        if (!_box!.isOpen) {
          // The app closed every box, ours included, with `Hive.close()`.
          _box = await _openBox();
          _outOfSync = true;
        }
        final box = _box!;
        if (_outOfSync) keys = {...box.keys.cast(), _stateKey, for (final queue in _queues.values) ...queue.keys};

        final entries = {for (final key in keys) key: _encode(key)};
        await box.putAll({
          for (final MapEntry(:key, :value) in entries.entries)
            if (value != null && value != box.get(key)) key: value,
        });
        await box.deleteAll([
          for (final MapEntry(:key, :value) in entries.entries)
            if (value == null) key,
        ]);
        _outOfSync = false;
      } catch (error) {
        _outOfSync = true;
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
