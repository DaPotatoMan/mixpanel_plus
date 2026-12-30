import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_plus/src/desktop_mixpanel.dart';

import 'helpers/test_app.dart';

void main() {
  late TestApp app;

  setUp(() => app = TestApp());

  test('opting out deletes what is waiting, and the profile of an identified user', () async {
    final client = await app.launch();
    await client.identify('user-123');
    await client.track('before');
    await client.optOut();
    await client.flush();

    check(app.server.sentTo(.track)).isEmpty;
    check(app.server.sentTo(.engage).single)
      ..[r'$distinct_id'].equals('user-123')
      ..containsKey(r'$delete');
  });

  test('opting out sends nothing for a user who was never identified', () async {
    final client = await app.launch();
    await client.updatePeople(.set('plan', 'pro'));
    await client.optOut();
    await client.flush();

    check(app.server.batches).isEmpty;
  });

  test('nothing is recorded while opted out', () async {
    final client = await app.launch();
    await client.optOut();

    final mixpanel = DesktopMixpanel(client)
      ..timeEvent('timed')
      ..setGroup('company', 'acme')
      ..getPeople().set('plan', 'pro')
      ..getGroup('company', 'acme').set('seats', '5')
      ..deleteGroup('company', 'acme');
    await mixpanel.identify('user-123');
    await mixpanel.track('during');
    await mixpanel.flush();

    check(app.server.batches).isEmpty;
    check(await mixpanel.getDistinctId()).startsWith(r'$device:');
    check(await mixpanel.getSuperProperties()).isNotNull().isEmpty;
  });

  test('the choice survives a restart, and the user stays forgotten', () async {
    final client = await app.launch();
    await client.identify('user-123');
    await client.optOut();

    final restarted = await app.launch();

    check(restarted.hasOptedOut).isTrue;
    check(restarted.distinctId).startsWith(r'$device:');
  });

  test('opting in is recorded, and recording starts again', () async {
    final client = await app.launch();
    await client.optOut();
    await client.optIn();
    await client.track('after');
    await client.flush();

    check(app.server.eventNames).deepEquals([r'$opt_in', 'after']);
  });

  test('the default of the app only applies until the user chooses', () async {
    final client = await app.launch(optOutByDefault: true);
    check(client.hasOptedOut).isTrue;
    await client.optIn();

    check((await app.launch(optOutByDefault: true)).hasOptedOut).isFalse;
  });

  test('hasOptedOutTracking tells the current choice', () async {
    final mixpanel = DesktopMixpanel(await app.launch());
    check(await mixpanel.hasOptedOutTracking()).equals(false);

    mixpanel.optOutTracking();
    check(await mixpanel.hasOptedOutTracking()).equals(true);

    mixpanel.optInTracking();
    check(await mixpanel.hasOptedOutTracking()).equals(false);
  });
}
