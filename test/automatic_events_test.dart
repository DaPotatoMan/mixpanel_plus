import 'dart:async';

import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_plus/src/http_api.dart';

import 'helpers/test_app.dart';
import 'helpers/warnings.dart';

void main() {
  late TestApp app;

  setUp(() => app = TestApp());

  group('first launch', () {
    test('is recorded once, with the super properties of that launch', () async {
      final client = await app.launch(trackAutomaticEvents: true, superProperties: {'channel': 'beta'});
      await client.identify('user-123');
      await client.flush();
      await (await app.launch(trackAutomaticEvents: true)).flush();

      check(app.server.eventNames).deepEquals([r'$ae_first_open', r'$identify']);
      check(app.server.eventProperties.first)
        ..containsKey(r'$ae_first_app_open_date')
        ..['channel'].equals('beta');
      check(app.server.sentTo(.engage).single)[r'$set_once'].isA<Json>().containsKey(r'$ae_first_app_open_date');
    });

    test('is not taken for one when nothing can be saved', () async {
      app.storage.isAvailable = false;
      captureWarnings();
      await (await app.launch(trackAutomaticEvents: true)).flush();

      check(app.server.batches).isEmpty;
    });
  });

  group('app updates', () {
    /// Launches each of [versions] in turn, and returns the versions that were
    /// recorded as an update.
    Future<List<dynamic>> updatesRecordedFor(List<String> versions) async {
      for (final version in versions) {
        app.version = version;
        await (await app.launch(trackAutomaticEvents: true)).flush();
      }
      return [
        for (final (i, name) in app.server.eventNames.indexed)
          if (name == r'$ae_updated') app.server.eventProperties[i][r'$ae_updated_version'],
      ];
    }

    test('an update is recorded when the app has a later version than ever before', () async {
      check(await updatesRecordedFor(['1.9.0', '1.10.0', '1.10.0', '1.9.0', '1.10.0'])).deepEquals(['1.10.0']);
    });

    test('version parts are compared as numbers, and a longer version is later', () async {
      check(await updatesRecordedFor(['2.0', '10.0', '10.0.1', '9.9.9'])).deepEquals(['10.0', '10.0.1']);
    });

    test('parts that are not numbers are compared as text', () async {
      check(await updatesRecordedFor(['1.0.0-beta', '1.0.0-alpha', '1.0.0-rc'])).deepEquals(['1.0.0-rc']);
    });
  });

  test('no launch or update is recorded unless the app asks for automatic events', () async {
    await (await app.launch()).flush();
    app.version = '2.0.0';
    await (await app.launch()).flush();
    await (await app.launch(trackAutomaticEvents: true)).flush();

    check(app.server.batches).isEmpty;
  });

  group('sessions', () {
    test('a session is recorded when the app leaves the front after 10 seconds or more', () {
      app.launchWithFakeTime(trackAutomaticEvents: true, (time, client) {
        unawaited(client.identify('user-123'));
        time.elapse(const Duration(milliseconds: 12340));
        app.becomes(.inactive);
        time.flushMicrotasks();

        check(app.server.eventNames).deepEquals([r'$identify', r'$ae_session']);
        check(app.server.eventProperties.last)[r'$ae_session_length'].equals(12.3);
        check(app.server.operations(.engage)).deepEquals([
          {
            r'$add': {r'$ae_total_app_sessions': 1},
          },
          {
            r'$add': {r'$ae_total_app_session_length': 12.3},
          },
        ]);
      });
    });

    test('exactly 10 seconds in front is a session, less is not', () {
      app.launchWithFakeTime(trackAutomaticEvents: true, (time, client) {
        time.elapse(const Duration(milliseconds: 9999));
        app.becomes(.inactive);
        time.flushMicrotasks();
        check(app.server.eventNames).isEmpty;

        app.becomes(.resumed);
        time.elapse(const Duration(seconds: 10));
        app.becomes(.inactive);
        time.flushMicrotasks();
        check(app.server.eventNames).deepEquals([r'$ae_session']);
      });
    });

    test('time away from the front is not part of a session', () {
      app.launchWithFakeTime(trackAutomaticEvents: true, (time, client) {
        time.elapse(const Duration(seconds: 15));
        app
          ..becomes(.inactive)
          ..becomes(.hidden);
        time.elapse(const Duration(seconds: 30));
        app
          ..becomes(.inactive)
          ..becomes(.resumed);
        time.flushMicrotasks();

        check(app.server.eventNames).deepEquals([r'$ae_session']);
        check(app.server.eventProperties.single)[r'$ae_session_length'].equals(15);
      });
    });

    test('the app is taken to be in front when it starts', () {
      app.launchWithFakeTime(trackAutomaticEvents: true, (time, client) {
        time.elapse(const Duration(seconds: 20));
        app.becomes(.inactive);
        time.flushMicrotasks();

        check(app.server.eventProperties.last)[r'$ae_session_length'].equals(20);
      });
    });

    test('no session is recorded unless the app asks for automatic events', () {
      app.launchWithFakeTime((time, client) {
        time.elapse(const Duration(seconds: 30));
        app.becomes(.inactive);
        time.flushMicrotasks();

        check(app.server.batches).isEmpty;
      });
    });
  });
}
