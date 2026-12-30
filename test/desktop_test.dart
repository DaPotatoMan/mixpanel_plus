import 'dart:async';
import 'dart:convert';

import 'package:basic_mixpanel/src/desktop_shared.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef Json = Map<String, dynamic>;

const queueKey = 'mixpanel.analytics.queue.token';

void main() {
  late FakeMixpanel server;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    server = FakeMixpanel();
  });

  group('batching', () {
    test('sends 100 events as two POSTs of 50, in order', () {
      fakeAsync((async) {
        final analytics = server.connect();
        for (var i = 0; i < 100; i++) {
          unawaited(analytics.track('event-$i', {}));
        }

        async.elapse(const Duration(seconds: 59));
        expect(server.batches, isEmpty);

        async.elapse(const Duration(seconds: 1));
        expect(server.batches.map((batch) => batch.length), [50, 50]);
        expect(server.eventNames, [for (var i = 0; i < 100; i++) 'event-$i']);
      });
    });

    test('uses the configured interval and stays idle without events', () {
      fakeAsync((async) {
        final analytics = server.connect(uploadInterval: const Duration(seconds: 5));
        async.flushMicrotasks();
        expect(async.pendingTimers, isEmpty);

        unawaited(analytics.track('opened', {}));
        async.elapse(const Duration(seconds: 5));

        expect(server.eventNames, ['opened']);
        expect(async.pendingTimers, isEmpty);
      });
    });

    test('flush uploads immediately to the right endpoints', () async {
      final analytics = server.connect();
      await analytics.track('opened', {'source': 'push'});
      await analytics.setPeopleProps({'plan': 'pro'});
      await analytics.flush();

      expect(server.requests.map((request) => request.url.toString()), [
        'https://example.com/track/?verbose=1&ip=1',
        'https://example.com/engage/?verbose=1&ip=1',
      ]);
      expect(server.properties.single, containsPair('source', 'push'));
      expect(server.batches.last.single[r'$set'], {'plan': 'pro'});
    });

    test('overlapping flushes do not send events twice', () async {
      final analytics = server.connect();
      await analytics.track('opened', {});
      await Future.wait([analytics.flush(), analytics.flush(), analytics.flush()]);

      expect(server.eventNames, ['opened']);
    });

    test('keeps events tracked while an upload is running', () async {
      final analytics = server.connect();
      await analytics.track('first', {});

      final gate = Completer<void>();
      server.onRequest = (_) => gate.future.then((_) => accepted());
      final flushing = analytics.flush();
      await pumpEventQueue();
      await analytics.track('second', {});
      gate.complete();
      await flushing;

      expect(server.eventNames, ['first', 'second']);
    });

    test('drops the oldest events once the queue is full', () async {
      final analytics = server.connect();
      await Future.wait([
        for (var i = 0; i < MixpanelAnalytics.maxQueueSize + 5; i++) analytics.track('event-$i', {}),
      ]);
      await analytics.flush();

      expect(server.eventNames, hasLength(MixpanelAnalytics.maxQueueSize));
      expect(server.eventNames.first, 'event-5');
    });
  });

  group('failures', () {
    test('keeps events while offline and sends them later', () {
      fakeAsync((async) {
        server.onRequest = (_) => throw ClientException('offline');
        unawaited(server.connect().track('opened', {}));

        async.elapse(const Duration(seconds: 60));
        expect(server.batches, hasLength(1));

        server
          ..batches.clear()
          ..onRequest = null;
        async.elapse(const Duration(seconds: 60));
        expect(server.eventNames, ['opened']);
      });
    });

    for (final status in [429, 503]) {
      test('backs off and resends the same event after a $status', () {
        fakeAsync((async) {
          server.onRequest = (_) => server.batches.length == 1 ? Response('', status) : accepted();
          final analytics = server.connect();
          unawaited(analytics.track('opened', {}));
          unawaited(analytics.flush());

          async.elapse(const Duration(milliseconds: 1900));
          expect(server.batches, hasLength(1));

          async.elapse(const Duration(seconds: 2));
          expect(server.batches, hasLength(2));
          expect(server.properties.first[r'$insert_id'], isNotEmpty);
          expect(server.properties.last[r'$insert_id'], server.properties.first[r'$insert_id']);
          expect(async.pendingTimers.where((timer) => !timer.isPeriodic && timer.duration.inSeconds == 60), isEmpty);
        });
      });
    }

    test('gives up on a request that never completes', () {
      fakeAsync((async) {
        server.onRequest = (_) => Completer<Response>().future;
        final analytics = server.connect();
        unawaited(analytics.track('opened', {}));
        var completed = false;
        unawaited(analytics.flush().then((_) => completed = true));

        async.elapse(const Duration(seconds: 30));
        expect(completed, isTrue);
      });
    });

    test('keeps events when something else answers, like a Wi-Fi login page', () async {
      server.onRequest = (_) => Response('<html></html>', 200);
      final analytics = server.connect();
      await analytics.track('opened', {});
      await analytics.flush();

      server
        ..batches.clear()
        ..onRequest = null;
      await analytics.flush();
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
        final analytics = server.connect();
        for (var i = 0; i < 60; i++) {
          await analytics.track('event-$i', {});
        }
        await analytics.flush();

        expect(delivered, [
          for (var i = 0; i < 60; i++)
            if (i != 37) 'event-$i',
        ]);
      });
    }

    test('a value that is not JSON fails its own call only', () async {
      final analytics = server.connect();
      await expectLater(analytics.track('bad', {'value': Object()}), throwsA(isA<JsonUnsupportedObjectError>()));
      await analytics.track('good', {});
      await analytics.flush();

      expect(server.eventNames, ['good']);
    });
  });

  group('persistence', () {
    test('uploads events from the last run right away, exactly once', () async {
      await server.connect().track('before restart', {});
      expect(server.batches, isEmpty);

      final restarted = server.connect();
      await restarted.track('after restart', {});
      await restarted.flush();

      expect(server.eventNames, ['before restart', 'after restart']);
      expect((await SharedPreferences.getInstance()).getString(queueKey), isNull);
    });

    test('restores without waiting for a new event', () async {
      await server.connect().track('before restart', {});
      server.connect();
      await pumpEventQueue();

      expect(server.eventNames, ['before restart']);
    });

    test('still works when saved data is corrupt', () async {
      SharedPreferences.setMockInitialValues({queueKey: '{not json'});
      final analytics = server.connect();
      await analytics.track('opened', {});
      await analytics.flush();

      expect(server.eventNames, ['opened']);
    });

    test('ignores changes the caller makes after tracking', () async {
      final properties = <String, dynamic>{'count': 1};
      final analytics = server.connect();
      final tracking = analytics.track('opened', properties);
      properties['count'] = 2;
      await tracking;
      await analytics.flush();

      expect(server.properties.single['count'], 1);
    });
  });

  group('super properties', () {
    test('are added to events but not to the profile', () async {
      final analytics = server.connect();
      await analytics.registerSuperProperties({'region': 'eu', 'plan': 'free'});
      await analytics.track('opened', {'plan': 'pro'});
      await analytics.flush();

      expect(server.requests.single.url.path, '/track/');
      expect(server.properties.single, allOf(containsPair('region', 'eu'), containsPair('plan', 'pro')));
    });

    test('registerOnce keeps existing values', () async {
      final analytics = server.connect();
      await analytics.registerSuperProperties({'region': 'eu'});
      await analytics.registerSuperPropertiesOnce({'region': 'us', 'plan': 'free'});
      await analytics.track('opened', {});
      await analytics.flush();

      expect(server.properties.single, allOf(containsPair('region', 'eu'), containsPair('plan', 'free')));
    });

    test('survive a restart until removed', () async {
      await server.connect().registerSuperProperties({'a': 1, 'b': 2, 'c': 3});

      final analytics = server.connect();
      await analytics.track('all', {});
      await analytics.unregisterSuperProperties(['a', 'b']);
      await analytics.track('some', {});
      await analytics.clearSuperProperties();
      await analytics.track('none', {});
      await analytics.flush();

      expect(
        [
          for (final event in server.properties) event.keys.where(const {'a', 'b', 'c'}.contains).toList(),
        ],
        [
          ['a', 'b', 'c'],
          ['c'],
          <String>[],
        ],
      );
    });
  });

  group('identity', () {
    test('persists an anonymous id until reset', () async {
      final first = server.connect();
      await first.track('opened', {});
      await first.flush();

      final second = server.connect();
      await second.track('opened', {});
      await second.reset();
      await second.track('opened', {});
      await second.flush();

      final [a, b, c] = [for (final event in server.properties) event['distinct_id'] as String];
      expect(a, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
      expect(b, a);
      expect(c, isNot(a));
    });

    test('identify merges the anonymous id before using the identified id', () async {
      final analytics = server.connect();
      await analytics.track('anonymous', {});
      await analytics.identify('user-123');
      await analytics.track('identified', {});
      await analytics.flush();

      final [anonymous, merge, identified] = server.properties;
      expect(server.eventNames, ['anonymous', r'$identify', 'identified']);
      expect(merge, {
        r'$identified_id': 'user-123',
        r'$anon_id': anonymous['distinct_id'],
        'token': 'token',
      });
      expect(identified['distinct_id'], 'user-123');
    });

    test('an anonymous id merged by an older version is not reused', () async {
      SharedPreferences.setMockInitialValues({
        'mixpanel.analytics.anonymous_id': 'merged-id',
        'mixpanel.analytics.anonymous_id_merged': true,
      });
      final analytics = server.connect();
      await analytics.track('opened', {});
      await analytics.flush();

      expect(server.properties.single['distinct_id'], isNot('merged-id'));
    });

    test('reset keeps queued events under their original user', () async {
      final analytics = server.connect();
      await analytics.identify('user-123');
      await analytics.registerSuperProperties({'region': 'eu'});
      await analytics.track('before', {});
      await analytics.reset();
      await analytics.track('after', {});
      await analytics.flush();

      final [_, before, after] = server.properties;
      expect(before['distinct_id'], 'user-123');
      expect(after['distinct_id'], isNot('user-123'));
      expect(after, isNot(contains('region')));
    });
  });
}

Response accepted() => Response('{"status": 1, "error": null}', 200);

/// Records uploads, and accepts them unless [onRequest] says otherwise.
class FakeMixpanel {
  final requests = <Request>[];
  final batches = <List<Json>>[];
  FutureOr<Response> Function(List<Json> batch)? onRequest;

  List<Json> get events => [for (final batch in batches) ...batch];
  List<String> get eventNames => [for (final event in events) ?event['event'] as String?];
  List<Json> get properties => [for (final event in events) ?event['properties'] as Json?];

  MixpanelAnalytics connect({Duration uploadInterval = const Duration(seconds: 60)}) => MixpanelAnalytics(
    token: 'token',
    baseApiUrl: 'https://example.com',
    uploadInterval: uploadInterval,
    client: MockClient((request) async {
      final data = utf8.decode(base64Decode(request.bodyFields['data']!));
      final batch = (jsonDecode(data) as List<dynamic>).cast<Json>();
      requests.add(request);
      batches.add(batch);
      return await onRequest?.call(batch) ?? accepted();
    }),
  );
}
