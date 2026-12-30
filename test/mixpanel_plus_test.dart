import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_flutter/codec/mixpanel_message_codec.dart';
import 'package:mixpanel_plus/mixpanel_plus.dart';
import 'package:mixpanel_plus/src/desktop_mixpanel.dart';

import 'src/test_storage.dart';

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('mixpanel_flutter', StandardMethodCodec(MixpanelMessageCodec()));
  final nativeCalls = <MethodCall>[];
  late List<String> warnings;

  setUp(() {
    TestStorage.install();
    warnings = captureWarnings();
    nativeCalls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      nativeCalls.add(call);
      return null;
    });
  });

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    test('uses the desktop client on ${platform.name}', () async {
      debugDefaultTargetPlatformOverride = platform;
      final mixpanel = await MixpanelPlus.init(platform.name, trackAutomaticEvents: true, superProperties: {'a': 1});
      await mixpanel.track('opened');

      expect(mixpanel, isA<DesktopMixpanel>());
      expect(await mixpanel.getSuperProperties(), {'a': 1});
      expect(nativeCalls, isEmpty);
      // No plugin answers in a test, and events are tracked without what it would say.
      expect(warnings, [contains('could not read the app version'), contains('could not read the computer model')]);
    });
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.macOS]) {
    test('uses the official SDK on ${platform.name}', () async {
      debugDefaultTargetPlatformOverride = platform;
      final mixpanel = await MixpanelPlus.init('token', trackAutomaticEvents: true, superProperties: {'a': 1});

      expect(mixpanel, isNot(isA<DesktopMixpanel>()));
      expect(nativeCalls.single.method, 'initialize');
      expect(
        nativeCalls.single.arguments,
        allOf(
          containsPair('token', 'token'),
          containsPair('trackAutomaticEvents', true),
          containsPair('optOutTrackingDefault', false),
          containsPair('superProperties', {'a': 1}),
          containsPair('config', {'ignore_dnt': true}),
          containsPair('serverURL', 'https://api-eu.mixpanel.com'),
        ),
      );
    });
  }

  test('the same token shares one desktop instance, even after a failed init', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await expectLater(
      MixpanelPlus.init('shared', trackAutomaticEvents: true, superProperties: {'bad': Object()}),
      throwsA(isA<Error>()),
    );
    final [first, second] = await Future.wait([
      MixpanelPlus.init('shared', trackAutomaticEvents: true),
      MixpanelPlus.init('shared', trackAutomaticEvents: true),
    ]);

    expect(first, same(second));
  });
}
