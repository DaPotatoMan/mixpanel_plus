import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:basic_mixpanel/src/desktop_client.dart';
import 'package:basic_mixpanel/src/desktop_device.dart';
import 'package:basic_mixpanel/src/desktop_queue.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';

import 'src/fake_server.dart';
import 'src/test_storage.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late TestStorage storage;
  late FakeServer server;

  setUp(() {
    storage = TestStorage.install();
    server = FakeServer();
  });

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  /// Runs [body] with a client and a clock that only moves when told to.
  void withFakeTime(
    void Function(FakeAsync async, DesktopClient client) body, {
    Duration uploadInterval = const Duration(seconds: 60),
    bool trackAutomaticEvents = false,
  }) {
    // Writing to a file never completes on a fake clock, so the client works
    // without one. It reports that, which isn't worth printing.
    storage.isAvailable = false;
    captureWarnings();
    fakeAsync((async) {
      late DesktopClient client;
      unawaited(
        server.connect(uploadInterval: uploadInterval, trackAutomaticEvents: trackAutomaticEvents).then((value) => client = value),
      );
      async.flushMicrotasks();
      body(async, client);
    });
  }

  group('batching', () {
    test('sends 100 events as two POSTs of 50, in order', () {
      withFakeTime((async, client) {
        for (var i = 0; i < 100; i++) {
          unawaited(client.track('event-$i'));
        }

        async.elapse(const Duration(seconds: 59));
        expect(server.batches, isEmpty);

        async.elapse(const Duration(seconds: 1));
        expect(server.batches.map((batch) => batch.length), [50, 50]);
        expect(server.eventNames, [for (var i = 0; i < 100; i++) 'event-$i']);
      });
    });

    test('uses the configured interval and stays idle without events', () {
      withFakeTime(uploadInterval: const Duration(seconds: 5), (async, client) {
        expect(async.pendingTimers, isEmpty);

        unawaited(client.track('opened'));
        async.elapse(const Duration(seconds: 5));

        expect(server.eventNames, ['opened']);
        expect(async.pendingTimers, isEmpty);
      });
    });

    test('uploads when the app is no longer in front', () {
      withFakeTime((async, client) {
        binding.handleAppLifecycleStateChanged(.resumed);
        unawaited(client.track('opened'));
        async.flushMicrotasks();
        expect(server.batches, isEmpty);

        binding.handleAppLifecycleStateChanged(.inactive);
        async.flushMicrotasks();
        expect(server.eventNames, ['opened']);
      });
    });

    test('overlapping flushes do not send events twice', () async {
      final client = await server.connect();
      await client.track('opened');
      await Future.wait([client.flush(), client.flush(), client.flush()]);

      expect(server.eventNames, ['opened']);
    });

    test('keeps events tracked while an upload is running', () async {
      final client = await server.connect();
      await client.track('first');

      final gate = Completer<void>();
      server.onRequest = (_) => gate.future.then((_) => accepted());
      final flushing = client.flush();
      await pumpEventQueue();
      await client.track('second');
      gate.complete();
      await flushing;

      expect(server.eventNames, ['first', 'second']);
    });

    test('drops the oldest events once the queue is full', () async {
      final client = await server.connect();
      await Future.wait([for (var i = 0; i < DesktopQueue.maxSize + 5; i++) client.track('event-$i')]);
      await client.flush();

      expect(server.eventNames, hasLength(DesktopQueue.maxSize));
      expect(server.eventNames.first, 'event-5');
    });
  });

  group('failures', () {
    test('keeps events while offline and sends them later', () {
      withFakeTime((async, client) {
        server.onRequest = (_) => throw ClientException('offline');
        unawaited(client.track('opened'));
        async.elapse(const Duration(seconds: 60));
        expect(server.batches, hasLength(1));

        server
          ..clear()
          ..onRequest = null;
        async.elapse(const Duration(seconds: 60));
        expect(server.eventNames, ['opened']);
      });
    });

    for (final status in [429, 503]) {
      test('backs off and resends the same event after a $status', () {
        withFakeTime((async, client) {
          server.onRequest = (_) => server.batches.length == 1 ? Response('', status) : accepted();
          unawaited(client.track('opened'));
          unawaited(client.flush());

          async.elapse(const Duration(milliseconds: 1900));
          expect(server.batches, hasLength(1));

          async.elapse(const Duration(seconds: 2));
          expect(server.batches, hasLength(2));
          final [first, second] = server.eventProperties;
          expect(first[r'$insert_id'], isNotEmpty);
          expect(second[r'$insert_id'], first[r'$insert_id']);
        });
      });
    }

    test('gives up on a request that never completes', () {
      withFakeTime((async, client) {
        server.onRequest = (_) => Completer<Response>().future;
        unawaited(client.track('opened'));
        var completed = false;
        unawaited(client.flush().then((_) => completed = true));

        async.elapse(const Duration(seconds: 30));
        expect(completed, isTrue);
      });
    });

    test('keeps events when something else answers, like a Wi-Fi login page', () async {
      server.onRequest = (_) => Response('<html></html>', 200);
      final client = await server.connect();
      await client.track('opened');
      await client.flush();

      server
        ..clear()
        ..onRequest = null;
      await client.flush();
      expect(server.eventNames, ['opened']);
    });

    for (final rejection in [Response('', 400), Response('{"status": 0, "error": "invalid"}', 200)]) {
      test('drops only the bad event after a ${rejection.statusCode} rejection', () async {
        final delivered = <String>[];
        server.onRequest = (batch) {
          final names = [for (final event in batch) event['event'] as String];
          if (names.contains('event-37')) return rejection;
          delivered.addAll(names);
          return accepted();
        };
        final client = await server.connect();
        for (var i = 0; i < 60; i++) {
          await client.track('event-$i');
        }
        await client.flush();

        expect(delivered, [
          for (var i = 0; i < 60; i++)
            if (i != 37) 'event-$i',
        ]);
      });
    }

    test('a value that cannot be sent fails its own call only', () async {
      final client = await server.connect();
      await expectLater(client.track('bad', {'value': Object()}), throwsA(isA<JsonUnsupportedObjectError>()));
      await client.track('good');
      await client.flush();

      expect(server.eventNames, ['good']);
    });
  });

  group('properties', () {
    test('every event describes the app, this library and the computer', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final client = await server.connect();
      await client.track('opened');
      await client.flush();

      final screen = binding.platformDispatcher.displays.first;
      expect(
        server.eventProperties.single,
        allOf([
          containsPair('mp_lib', 'flutter'),
          containsPair(r'$lib_version', DesktopDevice.libraryVersion),
          containsPair(r'$os', 'Windows'),
          containsPair(r'$os_version', Platform.operatingSystemVersion),
          containsPair(r'$manufacturer', 'LENOVO'),
          containsPair(r'$model', '20XW0026US'),
          containsPair(r'$wifi', true),
          containsPair(r'$app_version_string', '1.4.0'),
          containsPair(r'$app_build_number', '7'),
          containsPair(r'$screen_width', screen.size.width ~/ screen.devicePixelRatio),
          containsPair(r'$screen_height', screen.size.height ~/ screen.devicePixelRatio),
        ]),
      );
    });

    test(r'$wifi follows the network when the app comes back to the front', () async {
      final client = await server.connect();
      await client.track('on Wi-Fi');

      server.network = 'ethernet';
      binding
        ..handleAppLifecycleStateChanged(.inactive)
        ..handleAppLifecycleStateChanged(.resumed);
      await pumpEventQueue();
      await client.track('on a cable');
      await client.flush();

      expect([for (final properties in server.eventProperties) properties[r'$wifi']], [true, false]);
    });

    test('the library version is the one in pubspec.yaml', () {
      final version = RegExp(r'^version: (.+)$', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())![1];
      expect(DesktopDevice.libraryVersion, version);
    });

    test('ignores changes the caller makes after tracking', () async {
      final properties = <String, dynamic>{'count': 1};
      final client = await server.connect();
      final tracking = client.track('opened', properties);
      properties['count'] = 2;
      await tracking;
      await client.flush();

      expect(server.eventProperties.single['count'], 1);
    });

    test('converts dates and URIs', () async {
      final client = await server.connect();
      await client.track('opened', {
        'date': DateTime.utc(2026, 1, 2, 3, 4, 5, 678),
        'nested': [Uri.parse('https://example.com/a')],
      });
      await client.flush();

      expect(server.eventProperties.single, containsPair('date', '2026-01-02T03:04:05'));
      expect(server.eventProperties.single, containsPair('nested', ['https://example.com/a']));
    });
  });

  group('identity', () {
    test('the anonymous id survives restarts until reset', () async {
      final first = await server.connect();
      final second = await server.connect();
      expect(first.distinctId, startsWith(r'$device:'));
      expect(second.distinctId, first.distinctId);

      await second.reset();
      expect(second.distinctId, isNot(first.distinctId));
    });

    test('identify links anonymous activity to the user', () async {
      final client = await server.connect();
      await client.track('anonymous');
      await client.identify('user-123');
      await client.track('identified');
      await client.flush();

      expect(server.eventNames, ['anonymous', r'$identify', 'identified']);
      final [anonymous, identify, identified] = server.eventProperties;
      expect(anonymous, isNot(contains(r'$user_id')));
      expect(identify[r'$anon_distinct_id'], anonymous['distinct_id']);
      for (final event in [identify, identified]) {
        expect(event['distinct_id'], 'user-123');
        expect(event[r'$user_id'], 'user-123');
        expect(event[r'$device_id'], anonymous[r'$device_id']);
      }
    });

    test('the user is remembered, and identifying them again does nothing', () async {
      await (await server.connect()).identify('user-123');

      final restarted = await server.connect();
      expect(restarted.distinctId, 'user-123');
      await restarted.identify('user-123');
      await restarted.flush();

      expect(server.eventNames, [r'$identify']);
    });

    test('profile updates wait until the user is known', () async {
      final client = await server.connect();
      await client.updatePeople(.set('plan', 'pro'));
      await client.flush();
      expect(server.batches, isEmpty);

      final restarted = await server.connect();
      await restarted.identify('user-123');
      await restarted.flush();

      final update = server.sentTo('engage').single;
      expect(update[r'$distinct_id'], 'user-123');
      expect(update[r'$set'], {'plan': 'pro'});
    });

    test('reset keeps queued events under their original user', () async {
      final client = await server.connect();
      await client.identify('user-123');
      await client.registerSuperProperties({'region': 'eu'});
      await client.track('before');
      await client.reset();
      await client.track('after');
      await client.flush();

      final [_, before, after] = server.eventProperties;
      expect(before['distinct_id'], 'user-123');
      expect(after['distinct_id'], client.distinctId);
      expect(after, isNot(contains('region')));
      expect(after, isNot(contains(r'$user_id')));
    });
  });

  group('automatic events', () {
    test('records the first launch once, with the super properties of that launch', () async {
      final client = await server.connect(trackAutomaticEvents: true, superProperties: {'channel': 'beta'});
      await client.identify('user-123');
      await client.flush();
      await (await server.connect(trackAutomaticEvents: true)).flush();

      expect(server.eventNames, [r'$ae_first_open', r'$identify']);
      expect(server.eventProperties.first, allOf(contains(r'$ae_first_app_open_date'), containsPair('channel', 'beta')));
      expect(server.sentTo('engage').single[r'$set_once'], contains(r'$ae_first_app_open_date'));
    });

    test('records an update when the app has a later version than ever before', () async {
      for (final version in ['1.9.0', '1.10.0', '1.10.0', '1.9.0', '1.10.0']) {
        server.appVersion = version;
        await (await server.connect(trackAutomaticEvents: true)).flush();
      }

      expect(server.eventNames, [r'$ae_first_open', r'$ae_updated']);
      expect(server.eventProperties.last, containsPair(r'$ae_updated_version', '1.10.0'));
    });

    test('records no launch or update unless asked to', () async {
      await (await server.connect()).flush();
      server.appVersion = '2.0.0';
      await (await server.connect()).flush();
      await (await server.connect(trackAutomaticEvents: true)).flush();

      expect(server.batches, isEmpty);
    });

    test('records a session when the app leaves the front after 10 seconds or more', () {
      withFakeTime(trackAutomaticEvents: true, (async, client) {
        void appBecomes(List<AppLifecycleState> states) => states.forEach(binding.handleAppLifecycleStateChanged);

        unawaited(client.identify('user-123'));
        appBecomes([.resumed]);
        async.elapse(const Duration(milliseconds: 9900));
        appBecomes([.inactive, .resumed]);
        async.elapse(const Duration(milliseconds: 12340));
        appBecomes([.inactive, .hidden]);
        async.elapse(const Duration(seconds: 30));
        appBecomes([.inactive, .resumed]);
        async.flushMicrotasks();

        expect(server.eventNames, [r'$identify', r'$ae_session']);
        expect(server.eventProperties.last, containsPair(r'$ae_session_length', 12.3));
        expect(server.sentTo('engage'), [
          containsPair(r'$add', {r'$ae_total_app_sessions': 1}),
          containsPair(r'$add', {r'$ae_total_app_session_length': 12.3}),
        ]);
      });
    });

    test('records no session unless asked to', () {
      withFakeTime((async, client) {
        binding.handleAppLifecycleStateChanged(.resumed);
        async.elapse(const Duration(seconds: 30));
        binding.handleAppLifecycleStateChanged(.inactive);
        async.flushMicrotasks();

        expect(server.batches, isEmpty);
      });
    });

    test("doesn't take a launch for the first when nothing can be saved", () async {
      storage.isAvailable = false;
      captureWarnings();
      await (await server.connect(trackAutomaticEvents: true)).flush();

      expect(server.batches, isEmpty);
    });
  });

  group('opting out', () {
    test('deletes queued data and the profile, and stops recording, also after a restart', () async {
      final client = await server.connect();
      await client.identify('user-123');
      await client.track('before');
      await client.optOut();

      final restarted = await server.connect();
      expect(restarted.hasOptedOut, isTrue);
      expect(restarted.distinctId, isNot('user-123'));
      await restarted.track('during');
      await restarted.updatePeople(const .delete());
      await restarted.updateGroup('company', 'acme', const .delete());
      await restarted.optIn();
      await restarted.track('after');
      await restarted.flush();

      expect(server.eventNames, [r'$opt_in', 'after']);
      expect(server.sentTo('engage').single, allOf(containsPair(r'$distinct_id', 'user-123'), contains(r'$delete')));
      expect(server.sentTo('groups'), isEmpty);
    });

    test('sends nothing for a user who was never identified', () async {
      final client = await server.connect();
      await client.updatePeople(.set('plan', 'pro'));
      await client.optOut();
      await client.flush();

      expect(server.batches, isEmpty);
    });

    test('the default only applies until the user chooses', () async {
      final client = await server.connect(optOutByDefault: true);
      expect(client.hasOptedOut, isTrue);
      await client.optIn();

      expect((await server.connect(optOutByDefault: true)).hasOptedOut, isFalse);
    });
  });
}
