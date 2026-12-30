import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart';
import 'package:http/retry.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:synchronized/synchronized.dart';
import 'package:uuid/uuid.dart';

typedef _Json = Map<String, dynamic>;

enum _UploadResult {
  accepted,

  /// Mixpanel refused the data, so sending it again can't succeed.
  rejected,

  /// Mixpanel couldn't be reached or was busy, so the data is worth resending.
  failed,
}

/// Mixpanel client for platforms without a native SDK, built on the HTTP API.
///
/// Events are saved to disk, then uploaded in batches every [uploadInterval].
/// Anything that can't be delivered stays queued, including across restarts.
class MixpanelAnalytics {
  MixpanelAnalytics({
    required this.token,
    required this.baseApiUrl,
    this.uploadInterval = const Duration(seconds: 60),
    Client? client,
  }) : _http = RetryClient(
         client ?? Client(),
         retries: 2,
         when: (response) => response.statusCode == 429 || response.statusCode >= 500,
         // Mixpanel asks for a backoff that starts at 2s, with jitter.
         delay: (attempt) => Duration(seconds: 2 << attempt, milliseconds: Random().nextInt(1000)),
       ) {
    _ready = _load();
    unawaited(_uploadRestoredEvents());
  }

  static const maxBatchSize = 50;

  /// Oldest entries are dropped beyond this, so a long offline period can't
  /// grow storage forever. Applies to events and profile updates separately.
  static const maxQueueSize = 1000;

  static const _requestTimeout = Duration(seconds: 30);
  static const _anonymousIdKey = 'mixpanel.analytics.anonymous_id';
  static const _uuid = Uuid();

  final String token;
  final String baseApiUrl;
  final Duration uploadInterval;
  final Client _http;

  /// Pending data by API endpoint.
  final Map<String, List<_Json>> _queues = {'track': [], 'engage': []};
  final _Json _superProperties = {};
  String? _userId;
  String? _anonymousId;

  /// Completes once saved state is loaded. State must not be used before then.
  late final Future<void> _ready;
  SharedPreferences? _prefs;
  Future<void>? _pendingSave;
  Timer? _uploadTimer;
  final _storageLock = Lock();
  final _uploadLock = Lock();

  String get _queueKey => 'mixpanel.analytics.queue.$token';
  String get _superPropertiesKey => 'mixpanel.analytics.super_properties.$token';
  bool get _hasPending => _queues.values.any((queue) => queue.isNotEmpty);

  /// The identified user, or a generated id until [identify] is called.
  String get _distinctId => _userId ?? (_anonymousId ??= _uuid.v4());

  /// Identifies the user and merges their anonymous activity into [id].
  Future<void> identify(String id) async {
    await _ready;

    if (_userId == null) {
      _enqueue('track', {
        'event': r'$identify',
        'properties': {r'$identified_id': id, r'$anon_id': _distinctId, 'token': token},
      });
      // Already merged, so it must not be reused for another user.
      _anonymousId = null;
    }
    _userId = id;
    await _save();
  }

  /// Queues an event. Completes when it is saved, not when it is uploaded.
  Future<void> track(String event, Map<String, dynamic> properties) async {
    final time = DateTime.now().millisecondsSinceEpoch;
    final eventProperties = _snapshot(properties);
    await _ready;

    _enqueue('track', {
      'event': event,
      'properties': {
        ..._superProperties,
        ...eventProperties,
        'token': token,
        'time': time,
        'distinct_id': eventProperties['distinct_id'] ?? _distinctId,
        // Lets Mixpanel discard duplicates when a batch is sent twice.
        r'$insert_id': _uuid.v4(),
      },
    });
    await _save();
  }

  /// Queues an update of the user's profile.
  Future<void> setPeopleProps(Map<String, dynamic> props) async {
    final time = DateTime.now().millisecondsSinceEpoch;
    final profile = _snapshot(props);
    await _ready;

    _enqueue('engage', {
      r'$set': profile,
      r'$token': token,
      r'$time': time,
      r'$distinct_id': profile['distinct_id'] ?? _distinctId,
    });
    await _save();
  }

  /// Adds [props] to every future event.
  Future<void> registerSuperProperties(Map<String, dynamic> props) async {
    final added = _snapshot(props);
    await _ready;
    _superProperties.addAll(added);
    await _save();
  }

  /// Like [registerSuperProperties], but keeps values that are already set.
  Future<void> registerSuperPropertiesOnce(Map<String, dynamic> props) async {
    final added = _snapshot(props);
    await _ready;
    added.forEach((key, value) => _superProperties.putIfAbsent(key, () => value));
    await _save();
  }

  Future<void> unregisterSuperProperties(Iterable<String> props) async {
    final removed = props.toList();
    await _ready;
    removed.forEach(_superProperties.remove);
    await _save();
  }

  Future<void> clearSuperProperties() async {
    await _ready;
    _superProperties.clear();
    await _save();
  }

  /// Forgets the user and super properties. Queued data is still uploaded,
  /// since it already carries the identity it was recorded with.
  Future<void> reset() async {
    await _ready;
    _userId = null;
    _anonymousId = null;
    _superProperties.clear();
    await _save();
  }

  /// Uploads everything that is queued. Data that can't be delivered is kept.
  Future<void> flush() async {
    await _ready;
    await _uploadLock.synchronized(() async {
      _uploadTimer?.cancel();
      _uploadTimer = null;

      for (final MapEntry(key: endpoint, value: queue) in _queues.entries) {
        if (!await _upload(endpoint, queue)) break;
      }
    });
    _scheduleUpload();
  }

  void _enqueue(String endpoint, _Json data) {
    final queue = _queues[endpoint]!..add(data);
    if (queue.length > maxQueueSize) queue.removeRange(0, queue.length - maxQueueSize);
    _scheduleUpload();
  }

  void _scheduleUpload() {
    if (_hasPending) _uploadTimer ??= Timer(uploadInterval, () => unawaited(flush()));
  }

  /// Sends data left over from the last run without waiting for the timer, or
  /// an app that is only ever open briefly would never upload anything.
  Future<void> _uploadRestoredEvents() async {
    await _ready;
    if (_hasPending) await flush();
  }

  /// Returns `false` if Mixpanel is unavailable and [queue] still has data.
  Future<bool> _upload(String endpoint, List<_Json> queue) async {
    var batchSize = maxBatchSize;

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
        debugPrint('Mixpanel: dropped a rejected "$endpoint" entry');
        batchSize = maxBatchSize;
      }

      // The queue may have changed during the request, so don't rely on position.
      final done = Set<_Json>.identity()..addAll(batch);
      queue.removeWhere(done.contains);
      await _save();
    }
    return true;
  }

  Future<_UploadResult> _post(String endpoint, List<_Json> batch) async {
    try {
      final response = await _http
          .post(
            Uri.parse('$baseApiUrl/$endpoint/?verbose=1&ip=1'),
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
      if (result != .accepted) {
        debugPrint('Mixpanel: "$endpoint" upload ${result.name} (${response.statusCode}): ${response.body}');
      }
      return result;
    } catch (error) {
      debugPrint('Mixpanel: "$endpoint" upload failed: $error');
      return .failed;
    }
  }

  Future<void> _load() async {
    try {
      final prefs = _prefs = await SharedPreferences.getInstance();

      // Set by versions up to 0.0.2 to mark the saved id as already merged.
      const mergedKey = 'mixpanel.analytics.anonymous_id_merged';
      if (prefs.getBool(mergedKey) ?? false) {
        await prefs.remove(mergedKey);
      } else {
        _anonymousId = prefs.getString(_anonymousIdKey);
      }

      if (prefs.getString(_superPropertiesKey) case final saved?) {
        _superProperties.addAll(jsonDecode(saved) as _Json);
      }
      if (prefs.getString(_queueKey) case final saved?) {
        final queues = jsonDecode(saved) as _Json;
        for (final MapEntry(key: endpoint, value: queue) in _queues.entries) {
          queue.addAll((queues[endpoint] as List<dynamic>? ?? const []).cast<_Json>());
        }
      }
    } catch (error) {
      debugPrint('Mixpanel: could not load saved data: $error');
    }
  }

  /// Saves the current state. Calls made in a burst share one write, and
  /// writes never overlap.
  Future<void> _save() => _pendingSave ??= Future.microtask(
    () => _storageLock.synchronized(() {
      _pendingSave = null; // Later changes need a write of their own.
      return _write();
    }),
  );

  Future<void> _write() async {
    final prefs = _prefs;
    if (prefs == null) return;

    final state = {
      _queueKey: _hasPending ? jsonEncode(_queues) : null,
      _superPropertiesKey: _superProperties.isEmpty ? null : jsonEncode(_superProperties),
      _anonymousIdKey: _anonymousId,
    };
    try {
      for (final MapEntry(:key, :value) in state.entries) {
        if (value == prefs.getString(key)) continue;
        await (value == null ? prefs.remove(key) : prefs.setString(key, value));
      }
    } catch (error) {
      debugPrint('Mixpanel: could not save data: $error');
    }
  }

  /// Copies [props], so later changes by the caller have no effect. Throws here
  /// if a value isn't JSON, rather than when the whole queue is saved.
  static _Json _snapshot(_Json props) => jsonDecode(jsonEncode(props)) as _Json;
}
