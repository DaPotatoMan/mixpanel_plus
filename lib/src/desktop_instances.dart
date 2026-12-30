import 'package:mixpanel_flutter/mixpanel_flutter.dart';
import 'package:mixpanel_plus/src/desktop_client.dart';
import 'package:mixpanel_plus/src/desktop_mixpanel.dart';
import 'package:mixpanel_plus/src/http_api.dart';

final _instances = <String, Future<Mixpanel>>{};

/// Returns the Windows and Linux client for [token], and creates it at the
/// first call. Two clients for one token would overwrite each other's saved
/// events.
///
/// A later call registers its [superProperties] on the client that exists.
Future<Mixpanel> initDesktop(
  String token, {
  required bool trackAutomaticEvents,
  required bool optOutTrackingDefault,
  required Map<String, dynamic>? superProperties,
  required String? serverURL,
  required Duration uploadInterval,
}) async {
  // Checked before a client exists, so that a value that can't be sent fails
  // this call only.
  final properties = sendable(superProperties);

  final existing = _instances[token];
  if (existing == null) {
    return _instances[token] = DesktopClient.load(
      token: token,
      serverUrl: serverURL,
      uploadInterval: uploadInterval,
      optOutByDefault: optOutTrackingDefault,
      trackAutomaticEvents: trackAutomaticEvents,
      superProperties: properties,
    ).then(DesktopMixpanel.new);
  }

  final mixpanel = await existing;
  if (properties.isNotEmpty) await mixpanel.registerSuperProperties(properties);
  return mixpanel;
}
