import 'dart:async';

import 'package:basic_mixpanel/src/desktop_user.dart';
import 'package:basic_mixpanel/src/http_api.dart';

/// Records what the official SDK records without being asked: the first
/// launch and app updates.
///
/// This class decides which of them happened. The client tells it when the
/// app starts, and gets the events back through [_track] and [_updatePeople].
class DesktopAutomaticEvents {
  DesktopAutomaticEvents({required this._track, required this._updatePeople});

  final Future<void> Function(String event, Json properties) _track;
  final Future<void> Function(ProfileOperation operation) _updatePeople;

  /// Records the first launch, and the first launch of a version of the app
  /// that is later than any [user] has had.
  void appStarted({required bool isFirstLaunch, required String? appVersion, required DesktopUser user}) {
    if (isFirstLaunch) {
      // The profile is told too, like on iOS and macOS.
      final now = DateTime.now();
      unawaited(_track(r'$ae_first_open', {r'$ae_first_app_open_date': now}));
      unawaited(_updatePeople(.setOnce(r'$ae_first_app_open_date', now)));
    }

    final newest = user.appVersion;
    if (appVersion == null || (newest != null && !_isLater(appVersion, newest))) return;
    user.appVersion = appVersion;
    if (newest != null) unawaited(_track(r'$ae_updated', {r'$ae_updated_version': appVersion}));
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
