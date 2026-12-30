import 'dart:async';
import 'dart:convert';

import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_plus/src/desktop_mixpanel.dart';

import 'helpers/test_app.dart';

void main() {
  late TestApp app;

  setUp(() => app = TestApp());

  test('an event carries what Mixpanel needs to accept it', () {
    app.launchWithFakeTime((time, client) {
      unawaited(DesktopMixpanel(client).track('opened', properties: {'screen': 'home'}));
      unawaited(client.flush());
      time.flushMicrotasks();

      check(app.server.eventNames).deepEquals(['opened']);
      check(app.server.eventProperties.single)
        ..['screen'].equals('home')
        ..['token'].equals('token')
        ..['time'].equals(TestApp.startOfFakeTime.millisecondsSinceEpoch)
        ..['distinct_id'].equals(client.distinctId)
        ..[r'$insert_id'].isA<String>().isNotEmpty;
    });
  });

  test(r'every event has its own $insert_id', () async {
    final client = await app.launch();
    await client.track('opened');
    await client.track('opened');
    await client.flush();

    final [first, second] = app.server.eventProperties;
    check(second)[r'$insert_id'].not(.it()..equals(first[r'$insert_id']));
  });

  group('timed events', () {
    test('a timed event gets its duration in seconds, once', () {
      app.launchWithFakeTime((time, client) {
        final mixpanel = DesktopMixpanel(client)..timeEvent('upload');
        time.elapse(const Duration(milliseconds: 2500));
        unawaited(mixpanel.track('upload'));
        unawaited(mixpanel.track('upload'));
        unawaited(mixpanel.flush());
        time.flushMicrotasks();

        final [first, second] = app.server.eventProperties;
        check(first)[r'$duration'].equals(2.5);
        check(second).not(.it()..containsKey(r'$duration'));
      });
    });

    test('eventElapsedTime tells how long a timed event has been running', () {
      app.launchWithFakeTime((time, client) {
        final mixpanel = DesktopMixpanel(client)..timeEvent('upload');
        time.elapse(const Duration(milliseconds: 1500));

        double? elapsed;
        unawaited(mixpanel.eventElapsedTime('upload').then((value) => elapsed = value));
        time.flushMicrotasks();
        check(elapsed).equals(1.5);
      });
    });

    test('eventElapsedTime is 0 for an event that is not being timed', () async {
      final mixpanel = DesktopMixpanel(await app.launch());

      check(await mixpanel.eventElapsedTime('upload')).equals(0);
    });
  });

  group('property values', () {
    test('dates and URIs are converted to what Mixpanel takes, also inside lists and maps', () async {
      final client = await app.launch();
      await client.track('opened', {
        'date': DateTime.utc(2026, 1, 2, 3, 4, 5, 678),
        'local date': DateTime.utc(2026, 1, 2, 3, 4, 5).toLocal(),
        'list': [Uri.parse('https://example.com/a')],
        'map': {'date': DateTime.utc(2026)},
      });
      await client.flush();

      check(app.server.eventProperties.single)
        ..['date'].equals('2026-01-02T03:04:05')
        ..['local date'].equals('2026-01-02T03:04:05')
        ..['list'].isA<List<dynamic>>().deepEquals(['https://example.com/a'])
        ..['map'].isA<Map<String, dynamic>>().deepEquals({'date': '2026-01-01T00:00:00'});
    });

    test('changes the caller makes after tracking are ignored', () async {
      final properties = <String, dynamic>{'count': 1};
      final client = await app.launch();
      final tracking = client.track('opened', properties);
      properties['count'] = 2;
      await tracking;
      await client.flush();

      check(app.server.eventProperties.single)['count'].equals(1);
    });

    test('a value that cannot be sent fails its own call only', () async {
      final client = await app.launch();
      await check(client.track('bad', {'value': Object()})).throws<JsonUnsupportedObjectError>();
      await client.track('good');
      await client.flush();

      check(app.server.eventNames).deepEquals(['good']);
    });
  });
}
