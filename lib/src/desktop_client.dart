import 'dart:async';

import 'package:basic_mixpanel/src/desktop_automatic_events.dart';
import 'package:basic_mixpanel/src/desktop_device.dart';
import 'package:basic_mixpanel/src/desktop_queue.dart';
import 'package:basic_mixpanel/src/desktop_storage.dart';
import 'package:basic_mixpanel/src/desktop_uploader.dart';
import 'package:basic_mixpanel/src/desktop_user.dart';
import 'package:basic_mixpanel/src/http_api.dart';
import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart';
import 'package:synchronized/synchronized.dart';
import 'package:uuid/uuid.dart';

/// Mixpanel client for platforms without a native SDK, built on the HTTP API.
///
/// Data is saved to disk, then uploaded in batches every [uploadInterval] and
/// when the app is no longer in front. Anything that can't be delivered stays
/// queued, including across restarts.
///
/// Methods change state synchronously, so calls take effect in order even when
/// they aren't awaited. The returned futures complete once the change is saved.
///
/// This class decides what is recorded and when it is sent. [DesktopUser] and
/// [DesktopQueue] hold its state, [DesktopStorage] saves it, [DesktopUploader]
/// sends it, [DesktopDevice] describes where it was recorded and
/// [DesktopAutomaticEvents] adds what the official SDK records by itself.
class DesktopClient {
  DesktopClient._({
    required this.token,
    required String serverUrl,
    required this.uploadInterval,
    required Client client,
    required this._device,
    required bool trackAutomaticEvents,
  }) {
    if (trackAutomaticEvents) _automaticEvents = DesktopAutomaticEvents(track: track, updatePeople: updatePeople);
    _uploader = DesktopUploader(client, serverUrl: serverUrl, log: _log);
    _storage = DesktopStorage(
      token,
      encode: (key) => switch (key) {
        int() => _queue.encode(key),
        _userKey => _user.encode(),
        _ => null,
      },
      keys: () => [_userKey, ..._queue.keys],
      log: _log,
    );
  }

  /// Creates a client with the state saved by the last run.
  ///
  /// [superProperties] are registered before the automatic events are
  /// recorded, like the official SDK does.
  static Future<DesktopClient> load({
    required String token,
    required String serverUrl,
    Duration uploadInterval = const Duration(seconds: 60),
    bool optOutByDefault = false,
    bool trackAutomaticEvents = false,
    Json superProperties = const {},
    Client? client,
  }) async {
    final properties = sendable(superProperties);
    final instance = DesktopClient._(
      token: token,
      serverUrl: serverUrl,
      uploadInterval: uploadInterval,
      client: client ?? Client(),
      device: await DesktopDevice.load(),
      trackAutomaticEvents: trackAutomaticEvents,
    );
    await instance._storage.open();
    final isFirstLaunch = instance._storage.isNew;
    instance
      .._restore()
      .._user.optedOut ??= optOutByDefault
      .._user.superProperties.addAll(properties)
      .._automaticEvents?.appStarted(
        isFirstLaunch: isFirstLaunch,
        appVersion: instance._device.appVersion,
        user: instance._user,
      );
    await instance._saveUser();

    // Don't wait for the timer, or an app that is only ever open briefly would
    // never upload anything.
    if (instance._queue.isNotEmpty) unawaited(instance.flush());

    // The binding keeps the listener.
    AppLifecycleListener(onStateChange: instance._onAppStateChanged);
    return instance;
  }

  static const maxBatchSize = 50;
  static const _uuid = Uuid();

  /// The storage key of [_user]. Queued entries have number keys.
  static const _userKey = 'state';

  final String token;
  final Duration uploadInterval;
  final DesktopDevice _device;

  /// `null` unless the app asked for automatic events.
  DesktopAutomaticEvents? _automaticEvents;
  late final DesktopUploader _uploader;
  late final DesktopStorage _storage;

  final _user = DesktopUser();
  late final _queue = DesktopQueue(onChanged: _storage.markChanged);

  Timer? _uploadTimer;
  final _uploadLock = Lock();

  String get serverUrl => _uploader.serverUrl;
  set serverUrl(String value) => _uploader.serverUrl = value;
  bool get useIpForGeolocation => _uploader.useIpForGeolocation;
  set useIpForGeolocation(bool value) => _uploader.useIpForGeolocation = value;
  bool loggingEnabled = false;
  int _batchSize = maxBatchSize;
  int get batchSize => _batchSize;
  set batchSize(int value) => _batchSize = value.clamp(1, maxBatchSize);

  bool get hasOptedOut => _user.optedOut ?? false;
  String get distinctId => _user.distinctId;
  Json get superProperties => {..._user.superProperties};

  int get _now => clock.now().millisecondsSinceEpoch;

  /// Queues an event.
  Future<void> track(String event, [Json? properties]) async {
    if (hasOptedOut) return;

    final eventProperties = sendable(properties);
    final now = _now;
    final startedAt = _user.timedEvents.remove(event);
    _enqueue(.track, {
      'event': event,
      'properties': {
        ..._device.properties,
        // Lets Mixpanel discard duplicates when a batch is sent twice.
        r'$insert_id': _uuid.v4(),
        'token': token,
        'time': now,
        ..._user.eventOwner,
        if (startedAt != null) r'$duration': (now - startedAt) / 1000,
        ..._user.superProperties,
        ...eventProperties,
      },
    });
    if (startedAt != null) _storage.markChanged(_userKey);
    await _storage.save();
  }

  /// Makes [id] the current user, and links their anonymous activity to them.
  Future<void> identify(String id) async {
    if (hasOptedOut || id == _user.id) return;

    final previousId = distinctId;
    _user.id = id;
    unawaited(track(r'$identify', {r'$anon_distinct_id': previousId}));

    for (final update in _user.heldUpdates) {
      _enqueue(.engage, {...update, ..._user.profileOwner});
    }
    _user.heldUpdates.clear();
    await _saveUser();
  }

  /// Queues a change to the user's profile.
  Future<void> updatePeople(ProfileOperation operation) async {
    if (hasOptedOut) return;

    final update = {r'$token': token, r'$time': _now, ...sendable(operation.json)};
    if (_user.id == null) {
      _user.hold(update);
      await _saveUser();
    } else {
      _enqueue(.engage, {...update, ..._user.profileOwner});
      await _storage.save();
    }
  }

  /// Queues a change to a group's profile.
  Future<void> updateGroup(String groupKey, dynamic groupId, ProfileOperation operation) async {
    if (hasOptedOut) return;

    _enqueue(.groups, {
      r'$token': token,
      r'$time': _now,
      ...sendable({r'$group_key': groupKey, r'$group_id': groupId, ...operation.json}),
    });
    await _storage.save();
  }

  Future<void> registerSuperProperties(Json properties) async {
    _user.superProperties.addAll(sendable(properties));
    await _saveUser();
  }

  Future<void> registerSuperPropertiesOnce(Json properties) async {
    sendable(properties).forEach((key, value) => _user.superProperties.putIfAbsent(key, () => value));
    await _saveUser();
  }

  Future<void> unregisterSuperProperty(String name) async {
    _user.superProperties.remove(name);
    await _saveUser();
  }

  Future<void> clearSuperProperties() async {
    _user.superProperties.clear();
    await _saveUser();
  }

  Future<void> timeEvent(String event) async {
    if (hasOptedOut) return;
    _user.timedEvents[event] = _now;
    await _saveUser();
  }

  /// Seconds since [timeEvent] was called for [event], or 0 if it wasn't.
  double elapsedTime(String event) {
    final startedAt = _user.timedEvents[event];
    return startedAt == null ? 0 : (_now - startedAt) / 1000;
  }

  /// Forgets the user. Queued data is still uploaded, since it already carries
  /// the identity it was recorded with.
  Future<void> reset() async {
    _user.forget();
    await _saveUser();
  }

  /// Forgets the user, deletes all queued data and stops recording. Like the
  /// official SDK, this also deletes the profile of an identified user.
  Future<void> optOut() async {
    _queue.clear();
    if (_user.id != null) unawaited(updatePeople(const .delete()));
    _user
      ..forget()
      ..optedOut = true;
    await _saveUser();
  }

  Future<void> optIn() async {
    _user.optedOut = false;
    _storage.markChanged(_userKey);
    await track(r'$opt_in');
  }

  /// Uploads everything that is queued. Data that can't be delivered is kept.
  Future<void> flush() async {
    await _uploadLock.synchronized(() async {
      _uploadTimer?.cancel();
      _uploadTimer = null;

      for (final endpoint in Endpoint.values) {
        if (!await _upload(endpoint)) break;
      }
    });
    _scheduleUpload();
  }

  void _onAppStateChanged(AppLifecycleState state) {
    // First, so that a session that ends here is part of the upload below.
    _automaticEvents?.appStateChanged(state);
    if (state == .resumed) {
      // The computer may be on another network by now.
      unawaited(_device.refresh());
    } else {
      // Like the official SDK, because the app may be closed before the timer
      // runs.
      unawaited(flush());
    }
  }

  void _enqueue(Endpoint endpoint, Json data) {
    _queue.add(endpoint, data);
    _scheduleUpload();
  }

  void _scheduleUpload() {
    if (_queue.isNotEmpty) _uploadTimer ??= Timer(uploadInterval, () => unawaited(flush()));
  }

  /// Returns `false` if Mixpanel is unavailable and [endpoint] still has data.
  Future<bool> _upload(Endpoint endpoint) async {
    var batchSize = _batchSize;

    while (true) {
      final batch = _queue.oldest(endpoint, batchSize);
      if (batch.isEmpty) return true;
      final result = await _uploader.post(endpoint, [...batch.values]);

      if (result == .failed) return false;
      if (result == .rejected && batch.length > 1) {
        // Narrow it down, so one bad entry doesn't take valid ones with it.
        batchSize = batch.length ~/ 2;
        continue;
      }
      if (result == .rejected) {
        _log('dropped a rejected "${endpoint.name}" entry');
        batchSize = _batchSize;
      }

      _queue.remove(endpoint, batch.keys);
      await _storage.save();
    }
  }

  void _restore() {
    try {
      // Number keys come first and in order, so the queue is filled in the
      // order it was saved in.
      for (final MapEntry(:key, :value) in _storage.read().entries) {
        if (key is int) _queue.restore(key, value);
        if (key == _userKey) _user.restore(value);
      }
    } catch (error) {
      debugPrint('Mixpanel: could not read saved data: $error');
      _storage.markOutOfSync(); // Removes what couldn't be read.
    }
  }

  /// Saves a change to [_user]. Changes to [_queue] report themselves.
  Future<void> _saveUser() {
    _storage.markChanged(_userKey);
    return _storage.save();
  }

  void _log(String message) {
    if (loggingEnabled) debugPrint('Mixpanel: $message');
  }
}
