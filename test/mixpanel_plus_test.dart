import 'dart:io';

import 'package:checks/checks.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_plus/mixpanel_plus.dart';
import 'package:mixpanel_plus/src/desktop_mixpanel.dart';

import 'helpers/fake_native_plugin.dart';
import 'helpers/test_storage.dart';
import 'helpers/warnings.dart';

// `MixpanelPlus.init` keeps one client per token for as long as the tests of
// this file run, so every test that gets a desktop client uses its own token.
void main() {
  late FakeNativePlugin nativePlugin;
  late List<String> warnings;

  setUp(() {
    TestStorage.install();
    nativePlugin = FakeNativePlugin.install();
    warnings = captureWarnings();
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    test('${platform.name} gets the desktop client, which never calls the native plugin', () async {
      debugDefaultTargetPlatformOverride = platform;
      final mixpanel = await MixpanelPlus.init(platform.name, trackAutomaticEvents: true, superProperties: {'a': 1});
      await mixpanel.track('opened');

      check(mixpanel).isA<DesktopMixpanel>();
      check(await mixpanel.getSuperProperties()).isNotNull().deepEquals({'a': 1});
      check(nativePlugin.calls).isEmpty;
    });
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.macOS]) {
    test('${platform.name} gets the official SDK, with everything that was passed', () async {
      debugDefaultTargetPlatformOverride = platform;
      final mixpanel = await MixpanelPlus.init(
        'token',
        trackAutomaticEvents: true,
        superProperties: {'a': 1},
        config: {'ignore_dnt': true},
        serverURL: 'https://api-eu.mixpanel.com',
      );

      check(mixpanel).isNotA<DesktopMixpanel>();
      check(nativePlugin.calls.single.method).equals('initialize');
      check(nativePlugin.calls.single.arguments).isA<Map<dynamic, dynamic>>()
        ..['token'].equals('token')
        ..['trackAutomaticEvents'].equals(true)
        ..['optOutTrackingDefault'].equals(false)
        ..['superProperties'].isA<Map<dynamic, dynamic>>().deepEquals({'a': 1})
        ..['config'].isA<Map<dynamic, dynamic>>().deepEquals({'ignore_dnt': true})
        ..['serverURL'].equals('https://api-eu.mixpanel.com');
    });
  }

  test('the official SDK gets no server and no config that the app did not pass', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await MixpanelPlus.init('token', trackAutomaticEvents: true);

    check(nativePlugin.calls.single.arguments).isA<Map<dynamic, dynamic>>()
      ..['config'].isNull
      ..not(.it()..containsKey('serverURL'));
  });

  test('a web build gets a stub in place of the Windows and Linux client, which needs dart:io', () {
    // The first address of an import is the one used where there is no `dart:io`.
    List<String> importsOnWeb(String file) => [
      for (final match in RegExp(
        "^import 'package:mixpanel_plus/(.+?)'",
        multiLine: true,
      ).allMatches(File(file).readAsStringSync()))
        match[1]!,
    ];

    check(importsOnWeb('lib/mixpanel_plus.dart')).deepEquals(['src/desktop_instances_stub.dart']);
    check(importsOnWeb('lib/src/desktop_instances_stub.dart')).isEmpty;
  });

  group('on Windows and Linux', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.windows);

    test('events are recorded without the app version and computer model when they cannot be read', () async {
      // No plugin answers for them in a test, as on a computer where reading them fails.
      await MixpanelPlus.init('no plugins', trackAutomaticEvents: true);

      check(warnings).pairwiseMatches(
        ['could not read the app version', 'could not read the computer model'],
        (part) => .it()..contains(part),
        'contains',
      );
    });

    test('the same token gets the same client', () async {
      final [first, second] = await Future.wait([
        MixpanelPlus.init('same token', trackAutomaticEvents: true),
        MixpanelPlus.init('same token', trackAutomaticEvents: true),
      ]);

      check(first).identicalTo(second);
    });

    test('super properties passed with a token that has a client are registered on it', () async {
      final first = await MixpanelPlus.init('registered later', trackAutomaticEvents: true, superProperties: {'a': 1});
      await MixpanelPlus.init('registered later', trackAutomaticEvents: true, superProperties: {'b': 2});

      check(await first.getSuperProperties()).isNotNull().deepEquals({'a': 1, 'b': 2});
    });

    test('a super property that cannot be sent fails that call only', () async {
      await check(MixpanelPlus.init('bad value', trackAutomaticEvents: true, superProperties: {'bad': Object()})).throws<Error>();

      check(await MixpanelPlus.init('bad value', trackAutomaticEvents: true)).isA<DesktopMixpanel>();
    });
  });
}
