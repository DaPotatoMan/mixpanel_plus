import 'package:basic_mixpanel/src/desktop_client.dart';
import 'package:basic_mixpanel/src/desktop_mixpanel.dart';
import 'package:flutter/foundation.dart';
import 'package:mixpanel_flutter/mixpanel_flutter.dart';

export 'package:mixpanel_flutter/mixpanel_flutter.dart';

/// Creates [Mixpanel] instances that also work on Windows and Linux.
abstract final class BasicMixpanel {
  static final _desktopInstances = <String, Future<Mixpanel>>{};

  /// Like [Mixpanel.init], with support for Windows and Linux.
  ///
  /// Differs from [Mixpanel.init] in its defaults: [serverURL] is Mixpanel's EU
  /// server, and [config] ignores the browser's "Do Not Track" setting.
  ///
  /// [uploadInterval] is how often queued events are sent on Windows and Linux.
  /// [trackAutomaticEvents], [config], [featureFlags] and [autocaptureOptions]
  /// have no effect there. Later calls with the same [token] return the first
  /// instance on those platforms.
  static Future<Mixpanel> init(
    String token, {
    required bool trackAutomaticEvents,
    bool optOutTrackingDefault = false,
    Map<String, dynamic>? superProperties,
    Map<String, dynamic>? config = const {'ignore_dnt': true},
    FeatureFlagsConfig? featureFlags,
    String serverURL = 'https://api-eu.mixpanel.com',
    AutocaptureOptions? autocaptureOptions,
    Duration uploadInterval = const Duration(seconds: 60),
  }) {
    final isDesktop = !kIsWeb && (defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.linux);

    if (!isDesktop) {
      return Mixpanel.init(
        token,
        trackAutomaticEvents: trackAutomaticEvents,
        optOutTrackingDefault: optOutTrackingDefault,
        superProperties: superProperties,
        config: config,
        featureFlags: featureFlags,
        serverURL: serverURL,
        autocaptureOptions: autocaptureOptions,
      );
    }

    return _initDesktop(
      token,
      superProperties: superProperties,
      load: () => DesktopClient.load(
        token: token,
        serverUrl: serverURL,
        uploadInterval: uploadInterval,
        optOutByDefault: optOutTrackingDefault,
      ),
    );
  }

  static Future<Mixpanel> _initDesktop(
    String token, {
    required Map<String, dynamic>? superProperties,
    required Future<DesktopClient> Function() load,
  }) async {
    // Two instances would overwrite each other's saved events.
    final mixpanel = await (_desktopInstances[token] ??= load().then(DesktopMixpanel.new));
    if (superProperties != null) await mixpanel.registerSuperProperties(superProperties);
    return mixpanel;
  }
}
