import 'package:basic_mixpanel/basic_mixpanel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MixpanelConfig', () {
    test('uses documented defaults', () {
      const config = MixpanelConfig();

      expect(config.logging, isFalse);
      expect(config.serverUrl, 'https://api-eu.mixpanel.com');
      expect(config.uploadInterval, const Duration(seconds: 60));
    });

    test('accepts overrides', () {
      const config = MixpanelConfig(
        logging: true,
        serverUrl: 'https://api.mixpanel.com',
        uploadInterval: Duration(seconds: 5),
      );

      expect(config.logging, isTrue);
      expect(config.serverUrl, 'https://api.mixpanel.com');
      expect(config.uploadInterval, const Duration(seconds: 5));
    });
  });

  group('Mixpanel', () {
    test('creates an instance with the provided token', () {
      final mixpanel = Mixpanel.init('token-123');

      expect(mixpanel.token, 'token-123');
      expect(mixpanel, isA<Mixpanel>());
    });

    test('alias is exposed and completes', () async {
      final mixpanel = Mixpanel.init('token-123');

      await mixpanel.alias('user-456', 'anon-123');
    });

    test('reset clears the persisted anonymous id', () async {
      SharedPreferences.setMockInitialValues({'mixpanel.analytics.anonymous_id': 'anon-1'});
      final prefs = await SharedPreferences.getInstance();

      final mixpanel = Mixpanel.init('token-123');
      await mixpanel.reset();

      expect(prefs.getString('mixpanel.analytics.anonymous_id'), isNull);
    });

    test('flush is exposed and completes', () async {
      final mixpanel = Mixpanel.init('token-123');

      await mixpanel.flush();
    });

    test('unregisterSuperProperty is exposed and completes', () async {
      final mixpanel = Mixpanel.init('token-123');

      await mixpanel.unregisterSuperProperty('region');
    });

    test('unregisterSuperProperties is exposed and completes', () async {
      final mixpanel = Mixpanel.init('token-123');

      await mixpanel.unregisterSuperProperties(['region', 'plan']);
    });
  });
}
