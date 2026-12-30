import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_flutter/mixpanel_flutter.dart';
import 'package:mixpanel_plus/src/desktop_mixpanel.dart';
import 'package:mixpanel_plus/src/http_api.dart';

import 'helpers/fake_native_plugin.dart';
import 'helpers/test_app.dart';

// Compares our classes with the `mixpanel_flutter` that is installed, so that
// an update which changes what the official SDK does fails here. Only what the
// official SDK does in Dart can be compared. What its native code does is
// copied by hand, and tested in the other files.
void main() {
  late TestApp app;
  late FakeNativePlugin nativePlugin;
  late Mixpanel official;
  late Mixpanel ours;

  setUp(() async {
    app = TestApp();
    nativePlugin = FakeNativePlugin.install();
    official = Mixpanel('token');
    ours = DesktopMixpanel(await app.launch());
  });

  test('every public method of the official classes is overridden', () {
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
      check(because: 'the source of $official was not read correctly', expected).contains(known);
      check(because: '$ours must override these', expected.difference(methods(desktop, ours))).isEmpty;
    }
  });

  group('calls that the official SDK ignores', () {
    // The official SDK drops these in Dart, before they reach its native plugin.
    final ignoredCalls = <String, FutureOr<void> Function(Mixpanel mixpanel)>{
      "track('')": (mixpanel) => mixpanel.track(''),
      "track(' ')": (mixpanel) => mixpanel.track(' '),
      "trackWithGroups('', ...)": (mixpanel) => mixpanel.trackWithGroups('', {'a': 1}, {'company': 'acme'}),
      "identify('')": (mixpanel) => mixpanel.identify(''),
      "alias('', id)": (mixpanel) => mixpanel.alias('', 'old-id'),
      "alias(id, '')": (mixpanel) => mixpanel.alias('new-id', ''),
      "setServerURL('')": (mixpanel) => mixpanel.setServerURL(''),
      "unregisterSuperProperty('')": (mixpanel) => mixpanel.unregisterSuperProperty(''),
      "timeEvent('')": (mixpanel) => mixpanel.timeEvent(''),
      "setGroup('', id)": (mixpanel) => mixpanel.setGroup('', 'acme'),
      "addGroup('', id)": (mixpanel) => mixpanel.addGroup('', 'acme'),
      "removeGroup('', id)": (mixpanel) => mixpanel.removeGroup('', 'acme'),
      "deleteGroup('', id)": (mixpanel) => mixpanel.deleteGroup('', 'acme'),
      "getPeople().set('', value)": (mixpanel) => mixpanel.getPeople().set('', 1),
      "getPeople().setOnce('', value)": (mixpanel) => mixpanel.getPeople().setOnce('', 1),
      "getPeople().increment('', amount)": (mixpanel) => mixpanel.getPeople().increment('', 1),
      "getPeople().append('', value)": (mixpanel) => mixpanel.getPeople().append('', 1),
      "getPeople().union('', values)": (mixpanel) => mixpanel.getPeople().union('', [1]),
      "getPeople().remove('', value)": (mixpanel) => mixpanel.getPeople().remove('', 1),
      "getPeople().unset('')": (mixpanel) => mixpanel.getPeople().unset(''),
      "getGroup(key, id).set('', value)": (mixpanel) => mixpanel.getGroup('company', 'acme').set('', 'x'),
      "getGroup(key, id).setOnce('', value)": (mixpanel) => mixpanel.getGroup('company', 'acme').setOnce('', 'x'),
      "getGroup(key, id).unset('')": (mixpanel) => mixpanel.getGroup('company', 'acme').unset(''),
      "getGroup(key, id).remove('', value)": (mixpanel) => mixpanel.getGroup('company', 'acme').remove('', 'x'),
      "getGroup(key, id).union('', values)": (mixpanel) => mixpanel.getGroup('company', 'acme').union('', ['x']),
      "autocapture.trackScreenView('')": (mixpanel) => mixpanel.autocapture.trackScreenView(''),
      "autocapture.trackScreenLeave(' ')": (mixpanel) => mixpanel.autocapture.trackScreenLeave(' '),
      'autocapture.trackClick without an element id': (mixpanel) =>
          mixpanel.autocapture.trackClick(const ClickEvent(x: 1, y: 2, elementId: ' ')),
      'autocapture.trackRageClick at a position that is not a number': (mixpanel) =>
          mixpanel.autocapture.trackRageClick(const ClickEvent(x: double.nan, y: 2, elementId: 'buy')),
      'autocapture.trackDeadClick at an infinite position': (mixpanel) =>
          mixpanel.autocapture.trackDeadClick(const ClickEvent(x: 1, y: double.infinity, elementId: 'buy')),
    };

    for (final MapEntry(key: name, value: call) in ignoredCalls.entries) {
      test('$name does nothing here either', () async {
        // Identified, so that a profile update would be uploaded and not held.
        await ours.identify('user-123');
        await ours.flush();
        app.server.clear();

        await call(official);
        await call(ours);
        await ours.track('after');
        await ours.flush();

        check(because: 'the official SDK passes this call on, so it is not one to ignore', nativePlugin.calls).isEmpty;
        check(app.server.requests.single.url.toString()).equals('https://example.com/track/?verbose=1&ip=1');
        check(app.server.eventNames).deepEquals(['after']);
        check(await ours.getSuperProperties()).isNotNull().isEmpty;
      });
    }
  });

  group('click events', () {
    // The official SDK builds these in Dart, and hands them to its native
    // plugin as an ordinary event.
    final clicks = <String, (ClickEvent, Map<String, dynamic>?)>{
      'with every field': (
        const ClickEvent(x: 1.9, y: -2.2, elementId: 'buy', tagName: 'ElevatedButton', role: 'button', elements: '[]'),
        {'a': 1},
      ),
      'with only the required fields': (const ClickEvent(x: 1, y: 2, elementId: 'buy'), null),
      'with blank optional fields': (const ClickEvent(x: 1, y: 2, elementId: 'buy', tagName: ' ', role: '', elements: ''), null),
      'with properties of the app that are named like the fields of a click': (
        const ClickEvent(x: 1, y: 2, elementId: 'buy'),
        {
          r'$x': 99,
          r'$y': 99,
          r'$el_id': 'other',
          r'$el_tag_name': 'other',
          r'$attr-role': 'other',
          r'$elements': 'other',
          r'$mp_autocapture': false,
        },
      ),
    };

    for (final MapEntry(key: name, value: (click, properties)) in clicks.entries) {
      test('a click $name is recorded like the official SDK records it', () async {
        await official.autocapture.trackClick(click, properties: properties);
        await ours.track('any other event');
        await ours.autocapture.trackClick(click, properties: properties);
        await ours.flush();

        final {'eventName': officialName as String, 'properties': officialProperties as Map<dynamic, dynamic>} =
            nativePlugin.calls.single.arguments as Map<dynamic, dynamic>;
        final [anyOtherEvent, clicked] = app.server.eventProperties;
        check(app.server.eventNames.last).equals(officialName);
        check({
          for (final MapEntry(:key, :value) in clicked.entries)
            if (!anyOtherEvent.containsKey(key)) key: value,
        }).deepEquals(officialProperties);
      });
    }
  });
}
