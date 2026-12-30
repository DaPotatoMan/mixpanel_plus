import 'dart:io';

import 'package:basic_mixpanel/src/http_api.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_device_info_plus/flutter_device_info_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// What every event says about the app, this library and the computer, under
/// the official SDK's property names.
class DesktopDevice {
  DesktopDevice._(this._unchanging, this._network);

  static Future<DesktopDevice> load() async {
    final app = await _read('the app version', PackageInfo.fromPlatform);
    final computer = await _read('the computer model', const FlutterDeviceInfoPlus().getDeviceInfo);

    return DesktopDevice._({
      'mp_lib': 'flutter',
      r'$lib_version': libraryVersion,
      r'$os': defaultTargetPlatform == .windows ? 'Windows' : 'Linux',
      r'$os_version': Platform.operatingSystemVersion,
      if (computer != null) ...{
        r'$manufacturer': computer.manufacturer,
        r'$model': computer.model,
      },
      if (app != null && app.version.isNotEmpty) r'$app_version_string': app.version,
      if (app != null && app.buildNumber.isNotEmpty) r'$app_build_number': app.buildNumber,
    }, computer?.networkInfo);
  }

  /// Reads the network again, because the computer may have changed to another
  /// one since the app started.
  Future<void> refresh() async {
    // A computer that couldn't be read at the start can't be read now either.
    if (_network == null) return;
    _network = await _read('the network', const FlutterDeviceInfoPlus().getNetworkInfo) ?? _network;
  }

  /// Returns `null` if [read] fails, because events are still worth recording
  /// without [what] it reads.
  static Future<T?> _read<T>(String what, Future<T> Function() read) async {
    try {
      return await read();
    } catch (error) {
      debugPrint('Mixpanel: could not read $what: $error');
      return null;
    }
  }

  /// The version of this package. A test checks that it matches `pubspec.yaml`.
  static const libraryVersion = '0.1.0';

  /// What stays the same while the app runs.
  final Json _unchanging;

  /// `null` if the computer couldn't be read.
  NetworkInfo? _network;

  /// `null` if the app's version couldn't be read.
  String? get appVersion => _unchanging[r'$app_version_string'] as String?;

  /// The screen is read every time, because the engine may not have reported
  /// it yet when the app starts. Its size is in logical pixels, like on iOS
  /// and macOS.
  Json get properties {
    final screen = PlatformDispatcher.instance.displays.firstOrNull;
    return {
      ..._unchanging,
      if (_network case final network?) r'$wifi': network.connectionType == 'wifi',
      if (screen != null) ...{
        r'$screen_width': screen.size.width ~/ screen.devicePixelRatio,
        r'$screen_height': screen.size.height ~/ screen.devicePixelRatio,
      },
    };
  }
}
