import 'dart:async';
import 'dart:convert';

import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:mixpanel_plus/src/desktop_mixpanel.dart';
import 'package:mixpanel_plus/src/desktop_queue.dart';
import 'package:mixpanel_plus/src/http_api.dart';

import 'helpers/test_app.dart';

void main() {
  late TestApp app;

  setUp(() => app = TestApp());

  test('each method sends its profile operation', () async {
    final mixpanel = DesktopMixpanel(await app.launch());
    await mixpanel.identify('user-123');
    mixpanel.getPeople()
      ..set('age', 5)
      ..setOnce('first', 'x')
      ..increment('visits', 1)
      ..append('list', 'a')
      ..union('list', ['b'])
      ..remove('list', 'a')
      ..unset('age')
      ..clearCharges()
      ..deleteUser();
    await mixpanel.flush();

    check(app.server.operations(.engage)).deepEquals([
      {
        r'$set': {'age': 5},
      },
      {
        r'$set_once': {'first': 'x'},
      },
      {
        r'$add': {'visits': 1},
      },
      {
        r'$append': {'list': 'a'},
      },
      {
        r'$union': {
          'list': ['b'],
        },
      },
      {
        r'$remove': {'list': 'a'},
      },
      {
        r'$unset': ['age'],
      },
      {
        r'$set': {r'$transactions': <dynamic>[]},
      },
      {r'$delete': <String, dynamic>{}},
    ]);
  });

  test('a charge is added to the transactions, with the time it was made', () {
    app.launchWithFakeTime((time, client) {
      unawaited(client.identify('user-123'));
      DesktopMixpanel(client).getPeople().trackCharge(9.5, properties: {'sku': 'pro'});
      unawaited(client.flush());
      time.flushMicrotasks();

      check(app.server.operations(.engage)).deepEquals([
        {
          r'$append': {
            r'$transactions': {r'$amount': 9.5, r'$time': '2026-01-01T00:00:00', 'sku': 'pro'},
          },
        },
      ]);
    });
  });

  test('an update says whose profile it is for, and when it was made', () {
    app.launchWithFakeTime((time, client) {
      unawaited(client.identify('user-123'));
      DesktopMixpanel(client).getPeople().set('plan', 'pro');
      unawaited(client.flush());
      time.flushMicrotasks();

      check(app.server.sentTo(.engage).single)
        ..[r'$token'].equals('token')
        ..[r'$distinct_id'].equals('user-123')
        ..[r'$time'].equals(TestApp.startOfFakeTime.millisecondsSinceEpoch);
    });
  });

  test('updates wait until the user is known, also across a restart', () async {
    final client = await app.launch();
    await client.updatePeople(.set('plan', 'pro'));
    await client.flush();
    check(app.server.batches).isEmpty;

    final restarted = await app.launch();
    await restarted.identify('user-123');
    await restarted.flush();

    check(app.server.sentTo(.engage).single)
      ..[r'$distinct_id'].equals('user-123')
      ..[r'$set'].isA<Json>().deepEquals({'plan': 'pro'});
  });

  test('only the newest ${DesktopQueue.maxSize} updates are saved for a user who is not known yet', () async {
    final client = await app.launch();
    await Future.wait([for (var i = 0; i < DesktopQueue.maxSize + 5; i++) client.updatePeople(.set('step', i))]);

    // Read from the file, because the queue has the same limit and would hide
    // a missing one here once the user is identified.
    await Hive.close();
    final saved = jsonDecode((await app.storage.openBox()).get('state')!) as Json;
    check(saved)['heldPeopleUpdates'].isA<List<dynamic>>()
      ..length.equals(DesktopQueue.maxSize)
      ..first.isA<Json>()[r'$set'].isA<Json>().deepEquals({'step': 5});
  });
}
