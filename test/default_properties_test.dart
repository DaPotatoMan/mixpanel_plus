import 'dart:io';

import 'package:checks/checks.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_plus/src/desktop_device.dart';

import 'helpers/test_app.dart';

void main() {
  late TestApp app;

  setUp(() => app = TestApp());

  for (final (platform, os) in [(TargetPlatform.windows, 'Windows'), (TargetPlatform.linux, 'Linux')]) {
    test('every event describes the app, this library and the computer on $os', () async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final client = await app.launch();
      await client.track('opened');
      await client.flush();

      final screen = TestWidgetsFlutterBinding.instance.platformDispatcher.displays.first;
      check(app.server.eventProperties.single)
        ..['mp_lib'].equals('flutter')
        ..[r'$lib_version'].equals(DesktopDevice.libraryVersion)
        ..[r'$os'].equals(os)
        ..[r'$os_version'].equals(Platform.operatingSystemVersion)
        ..[r'$manufacturer'].equals('LENOVO')
        ..[r'$model'].equals('20XW0026US')
        ..[r'$wifi'].equals(true)
        ..[r'$app_version_string'].equals('1.4.0')
        ..[r'$app_build_number'].equals('7')
        ..[r'$screen_width'].equals(screen.size.width ~/ screen.devicePixelRatio)
        ..[r'$screen_height'].equals(screen.size.height ~/ screen.devicePixelRatio);
    });
  }

  test(r'$wifi follows the network when the app comes back to the front', () async {
    final client = await app.launch();
    await client.track('on Wi-Fi');

    app
      ..network = 'ethernet'
      ..becomes(.inactive)
      ..becomes(.resumed);
    await pumpEventQueue();
    await client.track('on a cable');
    await client.flush();

    check([for (final properties in app.server.eventProperties) properties[r'$wifi']]).deepEquals([true, false]);
  });

  test('the library version is the one in pubspec.yaml', () {
    final version = RegExp(r'^version: (.+)$', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())![1]!;

    check(DesktopDevice.libraryVersion).equals(version);
  });
}
