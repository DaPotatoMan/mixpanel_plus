import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_flutter/mixpanel_flutter.dart';
import 'package:mixpanel_plus/src/desktop_mixpanel.dart';

import 'helpers/test_app.dart';

// Feature flags aren't supported on Windows and Linux. An app that uses them
// must still work there, with the fallbacks it passes.
void main() {
  late FeatureFlags flags;

  setUp(() async => flags = DesktopMixpanel(await TestApp().launch()).getFeatureFlags());

  test('flags are never ready, and there are no variants', () async {
    await flags.loadFlags();
    await flags.updateContext({'plan': 'pro'});

    check(await flags.areFlagsReady()).isFalse;
    check(await flags.getAllVariants()).isEmpty;
  });

  test('every lookup returns the fallback it was given', () async {
    final fallback = MixpanelFlagVariant(key: 'control', value: 1);

    check(await flags.isEnabled('flag', true)).isTrue;
    check(await flags.isEnabled('flag', false)).isFalse;
    check(await flags.getVariantValue('flag', 'x')).equals('x');
    check(await flags.getVariant('flag', fallback)).identicalTo(fallback);
  });
}
