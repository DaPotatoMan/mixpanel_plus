import 'dart:convert';
import 'dart:io';

import 'package:basic_mixpanel/src/desktop_client.dart';
import 'package:basic_mixpanel/src/desktop_mixpanel.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_flutter/mixpanel_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'src/fake_server.dart';

void main() {
  late FakeServer server;
  late Mixpanel mixpanel;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    server = FakeServer();
    mixpanel = DesktopMixpanel(await server.connect());
  });

  /// The part of each update that says what to change.
  List<Json> operations(String endpoint) => [
    for (final update in server.sentTo(endpoint))
      {
        for (final MapEntry(:key, :value) in update.entries)
          if (!const {
            r'$token',
            r'$time',
            r'$distinct_id',
            r'$user_id',
            r'$device_id',
            r'$group_key',
            r'$group_id',
          }.contains(key))
            key: value,
      },
  ];

  test('overrides every public method of the official classes', () {
    // A method that isn't overridden calls the native plugin and fails, so this
    // reads the installed SDK's source to catch methods added by an update.
    final config = jsonDecode(File('.dart_tool/package_config.json').readAsStringSync()) as Json;
    final package = (config['packages'] as List<dynamic>).cast<Json>().singleWhere((p) => p['name'] == 'mixpanel_flutter');
    final sdk = File.fromUri(Uri.parse('${package['rootUri']}/lib/mixpanel_flutter.dart')).readAsStringSync();
    final desktop = File('lib/src/desktop_mixpanel.dart').readAsStringSync();

    Set<String> methods(String source, String className) {
      final start = source.indexOf(RegExp('^class $className\\b', multiLine: true));
      final body = source.substring(start, source.indexOf('\n}', start));
      final declaration = RegExp(r'^  (?! |static |final )[\w<>?, ]+? (?:get )?([a-z]\w*)(?:\(| =>| \{)', multiLine: true);
      return {for (final match in declaration.allMatches(body)) match[1]!};
    }

    for (final (official, ours, known) in [
      ('Mixpanel', 'DesktopMixpanel', 'autocapture'),
      ('People', 'DesktopPeople', 'increment'),
      ('MixpanelGroup', 'DesktopGroup', 'setOnce'),
      ('FeatureFlags', 'DesktopFeatureFlags', 'getVariantValue'),
      ('Autocapture', 'DesktopAutocapture', 'trackScreenView'),
    ]) {
      final expected = methods(sdk, official);
      expect(expected, contains(known), reason: 'the source of $official was not read correctly');
      expect(expected.difference(methods(desktop, ours)), isEmpty, reason: '$ours must override these');
    }
  });

  test('super properties are added to events, which can override them', () async {
    await mixpanel.registerSuperProperties({'region': 'eu', 'plan': 'free'});
    await mixpanel.registerSuperPropertiesOnce({'region': 'us', 'beta': true});
    await mixpanel.track('first', properties: {'plan': 'pro'});
    await mixpanel.unregisterSuperProperty('region');
    expect(await mixpanel.getSuperProperties(), {'plan': 'free', 'beta': true});
    await mixpanel.clearSuperProperties();
    await mixpanel.track('second');
    await mixpanel.flush();

    final [first, second] = server.eventProperties;
    expect(first, allOf(containsPair('region', 'eu'), containsPair('plan', 'pro'), containsPair('beta', true)));
    expect(second.keys, isNot(anyElement(isIn(['region', 'plan', 'beta']))));
  });

  test('timed events get a duration once', () async {
    mixpanel.timeEvent('upload');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await mixpanel.eventElapsedTime('upload'), greaterThan(0));
    expect(await mixpanel.eventElapsedTime('other'), 0);
    await mixpanel.track('upload');
    await mixpanel.track('upload');
    await mixpanel.flush();

    final [first, second] = server.eventProperties;
    expect(first[r'$duration'], allOf(greaterThan(0), lessThan(10)));
    expect(second, isNot(contains(r'$duration')));
  });

  test('people operations', () async {
    await mixpanel.identify('user-123');
    mixpanel.getPeople()
      ..set('age', 5)
      ..setOnce('first', 'x')
      ..increment('visits', 1)
      ..append('list', 'a')
      ..union('list', ['b'])
      ..remove('list', 'a')
      ..unset('age')
      ..trackCharge(9.5, properties: {'sku': 'pro'})
      ..clearCharges()
      ..deleteUser();
    await mixpanel.flush();

    final updates = operations('engage');
    final charge = (updates.removeAt(7)[r'$append'] as Json)[r'$transactions'] as Json;
    expect(charge, {r'$amount': 9.5, r'$time': matches(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$'), 'sku': 'pro'});
    expect(updates, [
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

  test('group membership is added to events and the profile', () async {
    await mixpanel.identify('user-123');
    mixpanel
      ..setGroup('company', 'acme')
      ..addGroup('company', 'globex')
      ..addGroup('company', 'globex');
    await mixpanel.track('two groups');
    mixpanel.removeGroup('company', 'acme');
    await mixpanel.track('one group');
    mixpanel.removeGroup('company', 'globex');
    await mixpanel.track('no group');
    await mixpanel.trackWithGroups('explicit', {'a': 1}, {'company': 'initech'});
    await mixpanel.flush();

    expect(
      [for (final event in server.eventProperties.skip(1)) event['company']],
      [
        ['acme', 'globex'],
        ['globex'],
        null,
        'initech',
      ],
    );
    expect(operations('engage').last, {
      r'$unset': ['company'],
    });
  });

  test('group profile operations', () async {
    mixpanel.getGroup('company', 'acme')
      ..set('plan', 'pro')
      ..setOnce('first', 'x')
      ..unset('plan')
      ..remove('tags', 'a')
      ..union('tags', ['b']);
    mixpanel.deleteGroup('company', 'acme');
    await mixpanel.flush();

    expect(server.requests.single.url.path, '/groups/');
    expect(
      server.sentTo('groups'),
      everyElement(allOf(containsPair(r'$group_key', 'company'), containsPair(r'$group_id', 'acme'))),
    );
    expect(operations('groups').map((update) => update.keys.single), [
      r'$set',
      r'$set_once',
      r'$unset',
      r'$remove',
      r'$union',
      r'$delete',
    ]);
  });

  test('alias, distinct id and opting out', () async {
    mixpanel.alias('new-id', 'old-id');
    await mixpanel.flush();
    expect(server.eventNames, [r'$create_alias']);
    expect(server.eventProperties.single, allOf(containsPair('alias', 'new-id'), containsPair('distinct_id', 'old-id')));

    await mixpanel.identify('user-123');
    expect(await mixpanel.getDistinctId(), 'user-123');
    await mixpanel.reset();
    expect(await mixpanel.getDistinctId(), startsWith(r'$device:'));

    expect(await mixpanel.hasOptedOutTracking(), isFalse);
    mixpanel.optOutTracking();
    expect(await mixpanel.hasOptedOutTracking(), isTrue);
    mixpanel.optInTracking();
    expect(await mixpanel.hasOptedOutTracking(), isFalse);
  });

  test('settings change how data is uploaded', () async {
    mixpanel
      ..setServerURL('https://proxy.example.com')
      ..setUseIpAddressForGeolocation(false)
      ..setFlushBatchSize(2);
    for (var i = 0; i < 3; i++) {
      await mixpanel.track('event-$i');
    }
    await mixpanel.flush();

    expect(server.batches.map((batch) => batch.length), [2, 1]);
    expect(server.requests.first.url.toString(), 'https://proxy.example.com/track/?verbose=1&ip=0');
  });

  test('blank names are ignored, like in the official SDK', () async {
    await mixpanel.track(' ');
    await mixpanel.identify('');
    mixpanel.getPeople().set('', 1);
    mixpanel.getGroup('company', 'acme').set('', 'x');
    await mixpanel.flush();

    expect(server.batches, isEmpty);
  });

  test('feature flags return the fallback', () async {
    final flags = mixpanel.getFeatureFlags();
    final fallback = MixpanelFlagVariant(key: 'control', value: 1);

    await flags.loadFlags();
    await flags.updateContext({});
    expect(await flags.areFlagsReady(), isFalse);
    expect(await flags.isEnabled('flag', true), isTrue);
    expect(await flags.getVariantValue('flag', 'x'), 'x');
    expect(await flags.getVariant('flag', fallback), same(fallback));
    expect(await flags.getAllVariants(), isEmpty);
  });

  test('manual clicks and screen views are tracked', () async {
    const click = ClickEvent(x: 1.5, y: 2, elementId: 'buy', role: 'button');
    final autocapture = mixpanel.autocapture;
    await autocapture.trackClick(click, properties: {'a': 1});
    await autocapture.trackRageClick(click);
    await autocapture.trackDeadClick(click);
    await autocapture.trackScreenView('Home');
    await autocapture.trackScreenLeave('Home');
    await mixpanel.flush();

    expect(server.eventNames, [r'$mp_click', r'$mp_rage_click', r'$mp_dead_click', r'$mp_page_view', r'$mp_page_leave']);
    expect(server.eventProperties.first, allOf(containsPair(r'$el_id', 'buy'), containsPair(r'$x', 1), containsPair('a', 1)));
    expect(server.eventProperties.last['current_page_title'], 'Home');
  });

  testWidgets('works inside the official autocapture widget', (tester) async {
    await tester.pumpWidget(MixpanelAutocaptureWidget(instance: mixpanel, child: const SizedBox()));
    expect(tester.takeException(), isNull);
  });
}
