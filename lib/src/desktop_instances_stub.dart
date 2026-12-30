import 'package:mixpanel_flutter/mixpanel_flutter.dart';

/// Takes the place of `desktop_instances.dart` in a web build, which can't
/// contain the Windows and Linux client because that needs `dart:io`.
///
/// It is never called: `MixpanelPlus.init` only asks for this client on
/// Windows and Linux.
Future<Mixpanel> initDesktop(
  String token, {
  required bool trackAutomaticEvents,
  required bool optOutTrackingDefault,
  required Map<String, dynamic>? superProperties,
  required String? serverURL,
  required Duration uploadInterval,
}) => throw UnsupportedError('The Windows and Linux client is not part of a web build.');
