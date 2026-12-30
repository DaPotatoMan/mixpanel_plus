import 'dart:convert';
import 'dart:io';

import 'package:checks/checks.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:mixpanel_plus/src/desktop_queue.dart';
import 'package:mixpanel_plus/src/http_api.dart';

import 'helpers/test_app.dart';
import 'helpers/warnings.dart';

void main() {
  late TestApp app;
  late List<String> warnings;

  setUp(() {
    app = TestApp();
    warnings = captureWarnings();
  });

  group('restarts', () {
    test('events from the last run are uploaded right away, exactly once', () async {
      await (await app.launch()).track('before restart');
      check(app.server.batches).isEmpty;

      await app.launch();
      await pumpEventQueue();
      check(app.server.eventNames).deepEquals(['before restart']);

      await (await app.launch()).flush();
      check(app.server.eventNames).deepEquals(['before restart']);
    });

    test('everything that was saved is restored, in order', () async {
      final client = await app.launch();
      await client.identify('user-123');
      await client.registerSuperProperties({'region': 'eu'});
      await client.timeEvent('timed');
      await client.track('first');
      await client.track('second');
      await client.updatePeople(.set('plan', 'pro'));
      await client.updateGroup('company', 'acme', .set('seats', 5));

      final restarted = await app.launch();
      await restarted.track('timed');
      await restarted.flush();

      check(app.server.eventNames).deepEquals([r'$identify', 'first', 'second', 'timed']);
      check(app.server.eventProperties.last)
        ..['region'].equals('eu')
        ..containsKey(r'$duration');
      check(app.server.sentTo(.engage).single)[r'$set'].isA<Json>().deepEquals({'plan': 'pro'});
      check(app.server.sentTo(.groups).single)[r'$group_id'].equals('acme');
    });

    test('new events come after restored ones', () async {
      final client = await app.launch();
      app.server.onRequest = (_) => throw const SocketException('offline');
      await client.track('first');

      final restarted = await app.launch();
      await restarted.track('second');
      app.server
        ..clear()
        ..onRequest = null;
      await (await app.launch()).flush();

      check(app.server.eventNames).deepEquals(['first', 'second']);
    });

    test('events dropped from a full queue stay dropped', () async {
      final client = await app.launch();
      await Future.wait([for (var i = 0; i < DesktopQueue.maxSize; i++) client.track('event-$i')]);
      await Future.wait([for (var i = 0; i < 5; i++) client.track('late-$i')]);

      await (await app.launch()).flush();

      check(app.server.eventNames).deepEquals([
        for (var i = 5; i < DesktopQueue.maxSize; i++) 'event-$i',
        for (var i = 0; i < 5; i++) 'late-$i',
      ]);
    });

    test('uploaded events are not sent again', () async {
      final client = await app.launch();
      await client.track('opened');
      await client.flush();
      app.server.clear();

      await (await app.launch()).flush();

      check(app.server.batches).isEmpty;
    });
  });

  group('a damaged file', () {
    test('what was saved before a write that was cut short is kept', () async {
      final client = await app.launch();
      await client.track('first');
      await client.track('second');
      await Hive.close();
      final saved = app.storage.file.readAsBytesSync();
      app.storage.file.writeAsBytesSync(saved.sublist(0, saved.length - 10));

      await (await app.launch()).flush();

      check(app.server.eventNames).deepEquals(['first']);
    });

    for (final (damage, content) in [('holds garbage', utf8.encode('{not json')), ('was zeroed', Uint8List(64))]) {
      test('the client starts fresh when the file $damage', () async {
        app.storage.file.writeAsBytesSync(content);
        await (await app.launch()).track('opened');

        await (await app.launch()).flush();

        check(app.server.eventNames).deepEquals(['opened']);
      });
    }

    test('entries that cannot be read are removed', () async {
      await (await app.storage.openBox()).putAll({5: 'not json', 'other': 'not ours'});

      await (await app.launch()).track('opened');
      check(warnings).single.contains('could not read saved data');
      warnings.clear();

      await (await app.launch()).flush();

      check(warnings).isEmpty;
      check(app.server.eventNames).deepEquals(['opened']);
      await Hive.close();
      check((await app.storage.openBox()).keys).deepEquals(['state']);
    });

    test('nothing is taken from a saved user that is only partly readable', () async {
      await (await app.storage.openBox()).put(
        'state',
        jsonEncode({
          'deviceId': 'saved-device',
          'userId': 'saved-user',
          'optedOut': true,
          'superProperties': <String, dynamic>{},
          'timedEvents': {'timed': 'not a number'},
          'heldPeopleUpdates': <dynamic>[],
        }),
      );

      final client = await app.launch();

      check(client.distinctId)
        ..startsWith(r'$device:')
        ..not(.it()..contains('saved-device'));
      check(client.hasOptedOut).isFalse;
    });
  });

  group('a file the client cannot use', () {
    test('events are kept in memory while another copy of the app has the file open', () async {
      final otherCopy = await Process.start('${Platform.environment['FLUTTER_ROOT']}/bin/cache/dart-sdk/bin/dart', [
        'test/helpers/other_copy.dart',
        app.storage.file.path,
      ]);
      addTearDown(() async {
        otherCopy.kill();
        await otherCopy.exitCode;
      });
      await otherCopy.stdout.transform(utf8.decoder).firstWhere((output) => output.contains('open'));

      final client = await app.launch();
      await client.track('opened');
      await client.flush();

      check(warnings).single.contains('storage is unavailable');
      check(app.server.eventNames).deepEquals(['opened']);
    });

    test('events are kept in memory when the app has nowhere to save to', () async {
      app.storage.isAvailable = false;
      final client = await app.launch();
      await client.track('opened');
      await client.flush();

      check(warnings).single.contains('storage is unavailable');
      check(app.server.eventNames).deepEquals(['opened']);
    });
  });

  // The app may use Hive too, and its `Hive.close()` closes our box with its own.
  for (final (action, closeBoxes) in [('closes', Hive.close), ('deletes', Hive.deleteFromDisk)]) {
    test('saving continues after the app $action every Hive box', () async {
      final client = await app.launch();
      await client.track('before');
      await closeBoxes();
      await client.track('after');

      await (await app.launch()).flush();

      check(app.server.eventNames).deepEquals(['before', 'after']);
    });
  }
}
