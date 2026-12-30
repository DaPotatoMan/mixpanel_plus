import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_plus/src/desktop_mixpanel.dart';

import 'helpers/test_app.dart';

void main() {
  late TestApp app;

  setUp(() => app = TestApp());

  test('a new user is anonymous, under an id that survives restarts', () async {
    final first = await app.launch();
    final second = await app.launch();

    check(first.distinctId).startsWith(r'$device:');
    check(second.distinctId).equals(first.distinctId);
  });

  test('identify links the anonymous activity to the user', () async {
    final client = await app.launch();
    await client.track('anonymous');
    await client.identify('user-123');
    await client.track('identified');
    await client.flush();

    check(app.server.eventNames).deepEquals(['anonymous', r'$identify', 'identified']);
    final [anonymous, identify, identified] = app.server.eventProperties;
    check(anonymous).not(.it()..containsKey(r'$user_id'));
    check(identify)[r'$anon_distinct_id'].equals(anonymous['distinct_id']);
    for (final event in [identify, identified]) {
      check(event)
        ..['distinct_id'].equals('user-123')
        ..[r'$user_id'].equals('user-123')
        ..[r'$device_id'].equals(anonymous[r'$device_id']);
    }
  });

  test('the user is remembered after a restart', () async {
    await (await app.launch()).identify('user-123');

    check(await DesktopMixpanel(await app.launch()).getDistinctId()).equals('user-123');
  });

  test('identifying the same user again does nothing', () async {
    final client = await app.launch();
    await client.identify('user-123');
    await client.identify('user-123');
    await client.flush();

    check(app.server.eventNames).deepEquals([r'$identify']);
  });

  test('reset makes the user anonymous again, under a new id', () async {
    final mixpanel = DesktopMixpanel(await app.launch());
    final anonymousId = await mixpanel.getDistinctId();
    await mixpanel.identify('user-123');
    await mixpanel.reset();

    check(await mixpanel.getDistinctId())
      ..startsWith(r'$device:')
      ..not(.it()..equals(anonymousId));
  });

  test('reset keeps queued events under their original user', () async {
    final client = await app.launch();
    await client.identify('user-123');
    await client.registerSuperProperties({'region': 'eu'});
    await client.track('before');
    await client.reset();
    await client.track('after');
    await client.flush();

    final [_, before, after] = app.server.eventProperties;
    check(before)['distinct_id'].equals('user-123');
    check(after)
      ..['distinct_id'].equals(client.distinctId)
      ..not(.it()..containsKey('region'))
      ..not(.it()..containsKey(r'$user_id'));
  });

  test('an alias is uploaded right away', () async {
    DesktopMixpanel(await app.launch()).alias('new-id', 'old-id');
    await pumpEventQueue();

    check(app.server.eventNames).deepEquals([r'$create_alias']);
    check(app.server.eventProperties.single)
      ..['alias'].equals('new-id')
      ..['distinct_id'].equals('old-id');
  });

  test('an alias for the same id is ignored', () async {
    final mixpanel = DesktopMixpanel(await app.launch())..alias('same-id', 'same-id');
    await mixpanel.flush();

    check(app.server.batches).isEmpty;
  });
}
