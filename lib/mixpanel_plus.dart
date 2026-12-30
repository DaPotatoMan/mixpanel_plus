import 'package:flutter/foundation.dart';
import 'package:mixpanel_flutter/mixpanel_flutter.dart';
import 'package:mixpanel_plus/src/desktop_instances_stub.dart'
    if (dart.library.io) 'package:mixpanel_plus/src/desktop_instances.dart';

export 'package:mixpanel_flutter/mixpanel_flutter.dart';

/// Creates [Mixpanel] instances that also work on Windows and Linux.
abstract final class MixpanelPlus {
  /// Like [Mixpanel.init], with support for Windows and Linux.
  ///
  /// Takes the options of [Mixpanel.init] with the same defaults, and adds
  /// [uploadInterval]: how often queued events are sent on Windows and Linux.
  /// [trackAutomaticEvents] records the first launch, app updates and sessions
  /// there. [config], [featureFlags] and [autocaptureOptions] have no effect
  /// there. Later calls with the same [token] return the first instance on
  /// those platforms.
  static Future<Mixpanel> init(
    String token, {
    required bool trackAutomaticEvents,
    bool optOutTrackingDefault = false,
    Map<String, dynamic>? superProperties,
    Map<String, dynamic>? config,
    FeatureFlagsConfig? featureFlags,
    String? serverURL,
    AutocaptureOptions? autocaptureOptions,
    Duration uploadInterval = const Duration(seconds: 60),
  }) {
    final isDesktop = !kIsWeb && (defaultTargetPlatform == .windows || defaultTargetPlatform == .linux);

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

    return initDesktop(
      token,
      trackAutomaticEvents: trackAutomaticEvents,
      optOutTrackingDefault: optOutTrackingDefault,
      superProperties: superProperties,
      serverURL: serverURL,
      uploadInterval: uploadInterval,
    );
  }
}
