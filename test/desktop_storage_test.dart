import 'dart:convert';
import 'dart:io';

import 'package:basic_mixpanel/src/desktop_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';

import 'src/fake_server.dart';
import 'src/test_storage.dart';

void main() {
  late TestStorage storage;
  late FakeServer server;
  late List<String> warnings;

  setUp(() {
    storage = TestStorage.install();
    server = FakeServer();
    warnings = captureWarnings();
  });

  test('uploads events from the last run right away, exactly once', () async {
    await (await server.connect()).track('before restart');
    expect(server.batches, isEmpty);

    final restarted = await server.connect();
    await restarted.track('after restart');
    await restarted.flush();
    final again = await server.connect();
    await again.flush();

    expect(server.eventNames, ['before restart', 'after restart']);
  });

  test('restores everything that was saved, in order', () async {
    final client = await server.connect();
    await client.identify('user-123');
    await client.registerSuperProperties({'region': 'eu'});
    await client.timeEvent('timed');
    await client.track('first');
    await client.track('second');
    await client.updatePeople({
      r'$set': {'plan': 'pro'},
    });
    await client.updateGroup('company', 'acme', {
      r'$set': {'seats': 5},
    });

    final restarted = await server.connect();
    await restarted.track('timed');
    await restarted.flush();

    expect(server.eventNames, [r'$identify', 'first', 'second', 'timed']);
    expect(server.eventProperties.last, allOf(containsPair('region', 'eu'), contains(r'$duration')));
    expect(server.sentTo('engage').single, containsPair(r'$set', {'plan': 'pro'}));
    expect(server.sentTo('groups').single, containsPair(r'$group_id', 'acme'));
  });

  test('events dropped from a full queue stay dropped after a restart', () async {
    final client = await server.connect();
    await Future.wait([for (var i = 0; i < DesktopClient.maxQueueSize; i++) client.track('event-$i')]);
    await Future.wait([for (var i = 0; i < 5; i++) client.track('late-$i')]);

    final restarted = await server.connect();
    await restarted.flush();

    expect(server.eventNames, [
      for (var i = 5; i < DesktopClient.maxQueueSize; i++) 'event-$i',
      for (var i = 0; i < 5; i++) 'late-$i',
    ]);
  });

  test('keeps what was saved before a write that was cut short', () async {
    final client = await server.connect();
    await client.track('first');
    await client.track('second');
    await Hive.close();
    final saved = storage.file().readAsBytesSync();
    storage.file().writeAsBytesSync(saved.sublist(0, saved.length - 10));

    final restarted = await server.connect();
    await restarted.flush();

    expect(server.eventNames, ['first']);
  });

  for (final (damage, content) in [('holds garbage', utf8.encode('{not json')), ('was zeroed', Uint8List(64))]) {
    test('starts fresh when the saved file $damage', () async {
      storage.file().writeAsBytesSync(content);
      final client = await server.connect();
      await client.track('opened');

      final restarted = await server.connect();
      await restarted.flush();

      expect(server.eventNames, ['opened']);
    });
  }

  test('removes saved entries it cannot read', () async {
    final box = await Hive.openBox<String>('mixpanel_token', path: storage.directory.path);
    await box.put(5, 'not json');

    await (await server.connect()).track('opened');
    expect(warnings.single, contains('could not read saved data'));
    warnings.clear();

    final restarted = await server.connect();
    await restarted.flush();

    expect(warnings, isEmpty);
    expect(server.eventNames, ['opened']);
  });

  test('keeps events in memory while another copy of the app has the file open', () async {
    final otherCopy = await Process.start('${Platform.environment['FLUTTER_ROOT']}/bin/cache/dart-sdk/bin/dart', [
      'test/src/other_copy.dart',
      storage.directory.path,
      'mixpanel_token',
    ]);
    addTearDown(() async {
      otherCopy.kill();
      await otherCopy.exitCode;
    });
    await otherCopy.stdout.transform(utf8.decoder).firstWhere((output) => output.contains('open'));

    final client = await server.connect();
    await client.track('opened');
    await client.flush();

    expect(warnings.single, contains('storage is unavailable'));
    expect(server.eventNames, ['opened']);
  });

  for (final (action, closeBoxes) in [('closes', Hive.close), ('deletes', Hive.deleteFromDisk)]) {
    test('keeps saving after the app $action every Hive box', () async {
      final client = await server.connect();
      await client.track('before');
      await closeBoxes();
      await client.track('after');

      final restarted = await server.connect();
      await restarted.flush();

      expect(server.eventNames, ['before', 'after']);
    });
  }
}
