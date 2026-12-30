import 'dart:async';
import 'dart:ui';

import 'package:basic_mixpanel/src/desktop_user.dart';
import 'package:basic_mixpanel/src/http_api.dart';
import 'package:clock/clock.dart';

/// Records what the official SDK records without being asked: the first
/// launch, app updates and sessions.
///
/// This class decides which of them happened. The client is told when the app
/// starts and when it comes to the front or leaves it, and gets the events
/// back through [_track] and [_updatePeople].
class DesktopAutomaticEvents {
  DesktopAutomaticEvents({required this._track, required this._updatePeople});

  /// Like in the official SDK, less time in front than this isn't a session.
  static const minSessionLength = Duration(seconds: 10);

  final Future<void> Function(String event, Json properties) _track;
  final Future<void> Function(ProfileOperation operation) _updatePeople;

  /// When the app came to the front, or `null` while it isn't there. It is
  /// taken to be in front when it starts.
  DateTime? _sessionStartedAt = clock.now();

  /// Records the first launch, and the first launch of a version of the app
  /// that is later than any [user] has had.
  void appStarted({required bool isFirstLaunch, required String? appVersion, required DesktopUser user}) {
    if (isFirstLaunch) {
      // The profile is told too, like on iOS and macOS.
      final now = clock.now();
      unawaited(_track(r'$ae_first_open', {r'$ae_first_app_open_date': now}));
      unawaited(_updatePeople(.setOnce(r'$ae_first_app_open_date', now)));
    }

    final newest = user.appVersion;
    if (appVersion == null || (newest != null && !_isLater(appVersion, newest))) return;
    user.appVersion = appVersion;
    if (newest != null) unawaited(_track(r'$ae_updated', {r'$ae_updated_version': appVersion}));
  }

  /// Starts a session when the app comes to the front, and records it when the
  /// app leaves.
  void appStateChanged(AppLifecycleState state) {
    final startedAt = _sessionStartedAt;
    _sessionStartedAt = state == .resumed ? clock.now() : null;
    if (state == .resumed || startedAt == null) return;

    final length = clock.now().difference(startedAt);
    if (length < minSessionLength) return;
    final seconds = (length.inMilliseconds / 100).round() / 10;
    unawaited(_track(r'$ae_session', {r'$ae_session_length': seconds}));
    unawaited(_updatePeople(.add(r'$ae_total_app_sessions', 1)));
    unawaited(_updatePeople(.add(r'$ae_total_app_session_length', seconds)));
  }
}

/// Whether [version] comes after [other]. Their parts are compared as numbers,
/// so 1.10.0 comes after 1.9.0.
bool _isLater(String version, String other) {
  final (parts, otherParts) = (version.split('.'), other.split('.'));
  for (final (i, part) in parts.indexed.take(otherParts.length)) {
    final order = switch ((int.tryParse(part), int.tryParse(otherParts[i]))) {
      (final number?, final otherNumber?) => number.compareTo(otherNumber),
      _ => part.compareTo(otherParts[i]),
    };
    if (order != 0) return order > 0;
  }
  return parts.length > otherParts.length;
}
