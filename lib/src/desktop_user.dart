import 'dart:convert';

import 'package:basic_mixpanel/src/desktop_queue.dart';
import 'package:basic_mixpanel/src/http_api.dart';
import 'package:uuid/uuid.dart';

/// Who the recorded data belongs to, and what is remembered about them.
///
/// This is everything that is saved but not queued.
class DesktopUser {
  static const _uuid = Uuid();

  /// Identifies this installation until the user is forgotten.
  String deviceId = _uuid.v4();

  /// The ID from `identify`, or `null` while the user is anonymous.
  String? id;

  /// `null` until the app's default or the user decides.
  bool? optedOut;

  /// The newest version of the app that has run here, or `null` if none was
  /// ever read.
  String? appVersion;

  final Json superProperties = {};

  /// When each timed event was started, in milliseconds since epoch.
  final Map<String, int> timedEvents = {};

  /// Profile updates made while anonymous, when it isn't known yet whose
  /// profile they belong to.
  final List<Json> heldUpdates = [];

  String get distinctId => id ?? '\$device:$deviceId';

  /// The properties that tie an event to this user.
  Json get eventOwner => {'distinct_id': distinctId, r'$device_id': deviceId, r'$user_id': ?id};

  /// The fields that tie a profile update to this user.
  Json get profileOwner => {r'$distinct_id': distinctId, r'$user_id': id, r'$device_id': deviceId};

  /// Keeps [update] until the user is identified.
  void hold(Json update) {
    heldUpdates.add(update);
    if (heldUpdates.length > DesktopQueue.maxSize) heldUpdates.removeAt(0);
  }

  /// Starts over as a new anonymous user. The opt-out choice and the app's
  /// version are kept, because they belong to this installation.
  void forget() {
    deviceId = _uuid.v4();
    id = null;
    superProperties.clear();
    timedEvents.clear();
    heldUpdates.clear();
  }

  /// What storage should hold for this user.
  String encode() => jsonEncode({
    'deviceId': deviceId,
    'userId': id,
    'optedOut': optedOut ?? false,
    'appVersion': appVersion,
    'superProperties': superProperties,
    'timedEvents': timedEvents,
    'heldPeopleUpdates': heldUpdates,
  });

  /// Brings back what an earlier run saved with [encode]. Changes nothing if
  /// [saved] can't be read.
  void restore(String saved) {
    final {
      'deviceId': deviceId as String,
      'userId': id as String?,
      'optedOut': optedOut as bool,
      'appVersion': appVersion as String?,
      'superProperties': superProperties as Json,
      'timedEvents': timedEvents as Json,
      'heldPeopleUpdates': heldUpdates as List<dynamic>,
    } = jsonDecode(saved) as Json;
    // Checked here, so that nothing below can fail halfway.
    final startTimes = Map<String, int>.from(timedEvents);
    final updates = List<Json>.from(heldUpdates);

    this.deviceId = deviceId;
    this.id = id;
    this.optedOut = optedOut;
    this.appVersion = appVersion;
    this.superProperties.addAll(superProperties);
    this.timedEvents.addAll(startTimes);
    this.heldUpdates.addAll(updates);
  }
}
