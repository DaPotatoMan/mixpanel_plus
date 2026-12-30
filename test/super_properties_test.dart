import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_flutter/mixpanel_flutter.dart';
import 'package:mixpanel_plus/src/desktop_mixpanel.dart';

import 'helpers/test_app.dart';

void main() {
  late TestApp app;
  late Mixpanel mixpanel;

  setUp(() async {
    app = TestApp();
    mixpanel = DesktopMixpanel(await app.launch());
  });

  test('are added to every event', () async {
    await mixpanel.registerSuperProperties({'region': 'eu'});
    await mixpanel.track('first');
    await mixpanel.track('second');
    await mixpanel.flush();

    check(app.server.eventProperties).every(.it()..['region'].equals('eu'));
  });

  test("an event's own property wins over a super property", () async {
    await mixpanel.registerSuperProperties({'plan': 'free'});
    await mixpanel.track('upgraded', properties: {'plan': 'pro'});
    await mixpanel.flush();

    check(app.server.eventProperties.single)['plan'].equals('pro');
  });

  test('registering replaces a value, registering once keeps it', () async {
    await mixpanel.registerSuperProperties({'region': 'eu', 'plan': 'free'});
    await mixpanel.registerSuperProperties({'plan': 'pro'});
    await mixpanel.registerSuperPropertiesOnce({'region': 'us', 'beta': true});

    check(await mixpanel.getSuperProperties()).isNotNull().deepEquals({'region': 'eu', 'plan': 'pro', 'beta': true});
  });

  test('unregistering removes one super property', () async {
    await mixpanel.registerSuperProperties({'region': 'eu', 'plan': 'free'});
    await mixpanel.unregisterSuperProperty('region');
    await mixpanel.track('opened');
    await mixpanel.flush();

    check(await mixpanel.getSuperProperties()).isNotNull().deepEquals({'plan': 'free'});
    check(app.server.eventProperties.single)
      ..['plan'].equals('free')
      ..not(.it()..containsKey('region'));
  });

  test('clearing removes them all', () async {
    await mixpanel.registerSuperProperties({'region': 'eu', 'plan': 'free'});
    await mixpanel.clearSuperProperties();

    check(await mixpanel.getSuperProperties()).isNotNull().isEmpty;
  });

  test('the app cannot change them through the map it gets back', () async {
    await mixpanel.registerSuperProperties({'region': 'eu'});
    (await mixpanel.getSuperProperties())!['region'] = 'us';

    check(await mixpanel.getSuperProperties()).isNotNull().deepEquals({'region': 'eu'});
  });

  test('the ones given at launch are registered, and replace saved ones', () async {
    await mixpanel.registerSuperProperties({'region': 'eu', 'plan': 'free'});

    final restarted = DesktopMixpanel(await app.launch(superProperties: {'plan': 'pro'}));

    check(await restarted.getSuperProperties()).isNotNull().deepEquals({'region': 'eu', 'plan': 'pro'});
  });
}
