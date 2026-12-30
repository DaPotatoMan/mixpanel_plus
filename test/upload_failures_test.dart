import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';

import 'helpers/fake_server.dart';
import 'helpers/test_app.dart';

void main() {
  late TestApp app;

  setUp(() => app = TestApp());

  test('keeps events while offline and sends them later', () {
    app.launchWithFakeTime((time, client) {
      app.server.onRequest = (_) => throw ClientException('offline');
      unawaited(client.track('opened'));
      time.elapse(const Duration(seconds: 60));
      check(app.server.batches).length.equals(1);

      app.server
        ..clear()
        ..onRequest = null;
      time.elapse(const Duration(seconds: 60));
      check(app.server.eventNames).deepEquals(['opened']);
    });
  });

  for (final status in [429, 500, 503]) {
    test('backs off and resends the same event after a $status', () {
      app.launchWithFakeTime((time, client) {
        app.server.onRequest = (_) => app.server.batches.length == 1 ? Response('', status) : accepted();
        unawaited(client.track('opened'));
        unawaited(client.flush());

        time.elapse(const Duration(milliseconds: 1900));
        check(app.server.batches).length.equals(1);

        time.elapse(const Duration(seconds: 2));
        check(app.server.batches).length.equals(2);
        final [first, second] = app.server.eventProperties;
        check(first)[r'$insert_id'].isA<String>().isNotEmpty;
        check(second)[r'$insert_id'].equals(first[r'$insert_id']);
      });
    });
  }

  test('stops resending after three attempts, and keeps the event for the next upload', () {
    app.launchWithFakeTime((time, client) {
      app.server.onRequest = (_) => Response('', 503);
      unawaited(client.track('opened'));
      unawaited(client.flush());
      time.elapse(const Duration(seconds: 59));
      check(app.server.batches).length.equals(3);

      app.server
        ..clear()
        ..onRequest = null;
      time.elapse(const Duration(seconds: 60));
      check(app.server.eventNames).deepEquals(['opened']);
    });
  });

  test('gives up on a request that never completes', () {
    app.launchWithFakeTime((time, client) {
      app.server.onRequest = (_) => Completer<Response>().future;
      unawaited(client.track('opened'));
      var completed = false;
      unawaited(client.flush().then((_) => completed = true));

      time.elapse(const Duration(seconds: 29));
      check(completed).isFalse;

      time.elapse(const Duration(seconds: 1));
      check(completed).isTrue;
    });
  });

  test('does not try the other endpoints while Mixpanel is unreachable', () async {
    final client = await app.launch();
    await client.identify('user-123');
    await client.updatePeople(.set('plan', 'pro'));
    app.server.onRequest = (_) => throw ClientException('offline');
    await client.flush();

    check(app.server.requests.map((request) => request.url.path)).deepEquals(['/track/']);
  });

  test('keeps events when something else answers, like a Wi-Fi login page', () async {
    app.server.onRequest = (_) => Response('<html></html>', 200);
    final client = await app.launch();
    await client.track('opened');
    await client.flush();

    app.server
      ..clear()
      ..onRequest = null;
    await client.flush();
    check(app.server.eventNames).deepEquals(['opened']);
  });

  for (final rejection in [Response('', 400), Response('', 413), Response('{"status": 0, "error": "invalid"}', 200)]) {
    test('drops only the bad event after a ${rejection.statusCode} rejection', () async {
      final delivered = <String>[];
      app.server.onRequest = (batch) {
        final names = [for (final event in batch) event['event'] as String];
        if (names.contains('event-37')) return rejection;
        delivered.addAll(names);
        return accepted();
      };
      final client = await app.launch();
      for (var i = 0; i < 60; i++) {
        await client.track('event-$i');
      }
      await client.flush();

      check(delivered).deepEquals([
        for (var i = 0; i < 60; i++)
          if (i != 37) 'event-$i',
      ]);
    });
  }

  test('a rejected event is not sent again', () async {
    app.server.onRequest = (_) => Response('', 400);
    final client = await app.launch();
    await client.track('bad');
    await client.flush();

    app.server
      ..clear()
      ..onRequest = null;
    await client.flush();
    check(app.server.batches).isEmpty;
  });
}
