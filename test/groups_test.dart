import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_flutter/mixpanel_flutter.dart';
import 'package:mixpanel_plus/src/desktop_mixpanel.dart';

import 'helpers/test_app.dart';

void main() {
  late TestApp app;
  late Mixpanel mixpanel;

  setUp(() async {
    app = TestApp();
    mixpanel = DesktopMixpanel(await app.launch());
    await mixpanel.identify('user-123');
  });

  /// The groups that the event tracked last says the user is in.
  Future<dynamic> groupsOnNextEvent() async {
    await mixpanel.track('opened');
    await mixpanel.flush();
    return app.server.eventProperties.last['company'];
  }

  group('membership', () {
    test('setGroup puts the user in a group, on later events and on their profile', () async {
      mixpanel.setGroup('company', 'acme');

      check(await groupsOnNextEvent()).isA<List<dynamic>>().deepEquals(['acme']);
      check(app.server.operations(.engage)).deepEquals([
        {
          r'$set': {
            'company': ['acme'],
          },
        },
      ]);
    });

    test('setGroup replaces the groups the user was in', () async {
      mixpanel
        ..setGroup('company', 'acme')
        ..addGroup('company', 'globex')
        ..setGroup('company', 'initech');

      check(await groupsOnNextEvent()).isA<List<dynamic>>().deepEquals(['initech']);
    });

    test('addGroup adds a group once', () async {
      mixpanel
        ..addGroup('company', 'acme')
        ..addGroup('company', 'globex')
        ..addGroup('company', 'globex');

      check(await groupsOnNextEvent()).isA<List<dynamic>>().deepEquals(['acme', 'globex']);
    });

    test('removeGroup takes the user out of one group', () async {
      mixpanel
        ..setGroup('company', 'acme')
        ..addGroup('company', 'globex')
        ..removeGroup('company', 'acme');

      check(await groupsOnNextEvent()).isA<List<dynamic>>().deepEquals(['globex']);
      check(app.server.operations(.engage).last).deepEquals({
        r'$set': {
          'company': ['globex'],
        },
      });
    });

    test('removing the last group removes the property from events and from the profile', () async {
      mixpanel
        ..setGroup('company', 'acme')
        ..removeGroup('company', 'acme');
      await mixpanel.track('opened');
      await mixpanel.flush();

      check(app.server.eventProperties.last).not(.it()..containsKey('company'));
      check(app.server.operations(.engage).last).deepEquals({
        r'$unset': ['company'],
      });
    });

    test('removeGroup ignores a group the user is not in', () async {
      mixpanel
        ..setGroup('company', 'acme')
        ..removeGroup('company', 'globex');

      check(await groupsOnNextEvent()).isA<List<dynamic>>().deepEquals(['acme']);
      check(app.server.operations(.engage)).length.equals(1);
    });

    test('trackWithGroups adds the groups to that event only', () async {
      await mixpanel.trackWithGroups('joined', {'seats': 5}, {'company': 'initech'});
      await mixpanel.track('opened');
      await mixpanel.flush();

      final [_, joined, opened] = app.server.eventProperties;
      check(joined)
        ..['seats'].equals(5)
        ..['company'].equals('initech');
      check(opened).not(.it()..containsKey('company'));
    });
  });

  group('group profiles', () {
    test('each method sends its profile operation for that group', () async {
      mixpanel.getGroup('company', 'acme')
        ..set('plan', 'pro')
        ..setOnce('first', 'x')
        ..unset('plan')
        ..remove('tags', 'a')
        ..union('tags', ['b']);
      await mixpanel.flush();

      check(app.server.sentTo(.groups)).every(
        .it()
          ..[r'$token'].equals('token')
          ..[r'$group_key'].equals('company')
          ..[r'$group_id'].equals('acme'),
      );
      check(app.server.operations(.groups)).deepEquals([
        {
          r'$set': {'plan': 'pro'},
        },
        {
          r'$set_once': {'first': 'x'},
        },
        {
          r'$unset': ['plan'],
        },
        {
          r'$remove': {'tags': 'a'},
        },
        {
          r'$union': {
            'tags': ['b'],
          },
        },
      ]);
    });

    test('deleteGroup deletes the profile of that group', () async {
      mixpanel.deleteGroup('company', 'acme');
      await mixpanel.flush();

      check(app.server.sentTo(.groups).single)
        ..[r'$group_key'].equals('company')
        ..[r'$group_id'].equals('acme')
        ..containsKey(r'$delete');
    });
  });
}
