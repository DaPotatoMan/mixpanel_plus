import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_plus/src/desktop_client.dart';
import 'package:mixpanel_plus/src/desktop_mixpanel.dart';
import 'package:mixpanel_plus/src/desktop_queue.dart';

import 'helpers/fake_server.dart';
import 'helpers/test_app.dart';

void main() {
  late TestApp app;

  setUp(() => app = TestApp());

  test('sends 100 events as two POSTs of 50, in order', () {
    app.launchWithFakeTime((time, client) {
      for (var i = 0; i < 100; i++) {
        unawaited(client.track('event-$i'));
      }

      time.elapse(const Duration(seconds: 59));
      check(app.server.batches).isEmpty;

      time.elapse(const Duration(seconds: 1));
      check(app.server.batches.map((batch) => batch.length)).deepEquals([50, 50]);
      check(app.server.eventNames).deepEquals([for (var i = 0; i < 100; i++) 'event-$i']);
    });
  });

  test('uploads at the configured interval', () {
    app.launchWithFakeTime(uploadInterval: const Duration(seconds: 5), (time, client) {
      unawaited(client.track('opened'));

      time.elapse(const Duration(milliseconds: 4999));
      check(app.server.batches).isEmpty;

      time.elapse(const Duration(milliseconds: 1));
      check(app.server.eventNames).deepEquals(['opened']);
    });
  });

  test('runs no timer while nothing is waiting', () {
    app.launchWithFakeTime((time, client) {
      check(time.pendingTimers).isEmpty;

      unawaited(client.track('opened'));
      check(time.pendingTimers).length.equals(1);

      time.elapse(const Duration(seconds: 60));
      check(time.pendingTimers).isEmpty;
    });
  });

  test('a manual flush restarts the interval', () {
    app.launchWithFakeTime((time, client) {
      unawaited(client.track('first'));
      time.elapse(const Duration(seconds: 40));
      unawaited(client.flush());
      time.flushMicrotasks();
      unawaited(client.track('second'));

      time.elapse(const Duration(seconds: 59));
      check(app.server.eventNames).deepEquals(['first']);

      time.elapse(const Duration(seconds: 1));
      check(app.server.eventNames).deepEquals(['first', 'second']);
    });
  });

  test('uploads when the app is no longer in front', () {
    app.launchWithFakeTime((time, client) {
      unawaited(client.track('opened'));
      time.flushMicrotasks();
      check(app.server.batches).isEmpty;

      app.becomes(.inactive);
      time.flushMicrotasks();
      check(app.server.eventNames).deepEquals(['opened']);
    });
  });

  test('sends events, profile updates and group updates to their own endpoints', () async {
    final client = await app.launch();
    await client.identify('user-123');
    await client.updatePeople(.set('plan', 'pro'));
    await client.updateGroup('company', 'acme', .set('seats', 5));
    await client.flush();

    check(app.server.requests.map((request) => request.url.path)).deepEquals(['/track/', '/engage/', '/groups/']);
  });

  test('overlapping flushes do not send events twice', () async {
    final client = await app.launch();
    await client.track('opened');
    await Future.wait([client.flush(), client.flush(), client.flush()]);

    check(app.server.eventNames).deepEquals(['opened']);
  });

  test('keeps events tracked while an upload is running', () async {
    final client = await app.launch();
    await client.track('first');

    final gate = Completer<void>();
    app.server.onRequest = (_) => gate.future.then((_) => accepted());
    final flushing = client.flush();
    await pumpEventQueue();
    await client.track('second');
    gate.complete();
    await flushing;

    check(app.server.eventNames).deepEquals(['first', 'second']);
  });

  test('drops the oldest events once the queue is full', () async {
    final client = await app.launch();
    await Future.wait([for (var i = 0; i < DesktopQueue.maxSize + 5; i++) client.track('event-$i')]);
    await client.flush();

    check(app.server.eventNames)
      ..length.equals(DesktopQueue.maxSize)
      ..first.equals('event-5');
  });

  group('settings', () {
    test("uploads go to Mixpanel's US server when the app names no server", () async {
      final client = await app.launch(serverUrl: null);
      await client.track('opened');
      await client.flush();

      check(app.server.requests.single.url.toString()).equals('https://api.mixpanel.com/track/?verbose=1&ip=1');
    });

    test('setServerURL changes where uploads go', () async {
      final mixpanel = DesktopMixpanel(await app.launch())..setServerURL('https://proxy.example.com');
      await mixpanel.track('opened');
      await mixpanel.flush();

      check(app.server.requests.single.url.toString()).equals('https://proxy.example.com/track/?verbose=1&ip=1');
    });

    test('setUseIpAddressForGeolocation(false) asks Mixpanel not to locate the user', () async {
      final mixpanel = DesktopMixpanel(await app.launch())..setUseIpAddressForGeolocation(false);
      await mixpanel.track('opened');
      await mixpanel.flush();

      check(app.server.requests.single.url.queryParameters)['ip'].equals('0');
    });

    test('setFlushBatchSize changes how many events one POST carries', () async {
      final mixpanel = DesktopMixpanel(await app.launch())..setFlushBatchSize(2);
      for (var i = 0; i < 3; i++) {
        await mixpanel.track('event-$i');
      }
      await mixpanel.flush();

      check(app.server.batches.map((batch) => batch.length)).deepEquals([2, 1]);
    });

    test('setFlushBatchSize stays within 1 and ${DesktopClient.maxBatchSize}', () async {
      final client = await app.launch();

      DesktopMixpanel(client).setFlushBatchSize(0);
      check(client.batchSize).equals(1);

      DesktopMixpanel(client).setFlushBatchSize(500);
      check(client.batchSize).equals(DesktopClient.maxBatchSize);
    });
  });
}
