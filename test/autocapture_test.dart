import 'package:checks/checks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_flutter/mixpanel_flutter.dart';
import 'package:mixpanel_plus/src/desktop_mixpanel.dart';

import 'helpers/test_app.dart';

// What a click event holds is compared with the official SDK in
// official_sdk_parity_test.dart.
void main() {
  late TestApp app;
  late Mixpanel mixpanel;

  setUp(() async {
    app = TestApp();
    mixpanel = DesktopMixpanel(await app.launch());
  });

  test('clicks reported by the app are recorded under the official event names', () async {
    const click = ClickEvent(x: 1, y: 2, elementId: 'buy');
    await mixpanel.autocapture.trackClick(click);
    await mixpanel.autocapture.trackRageClick(click);
    await mixpanel.autocapture.trackDeadClick(click);
    await mixpanel.flush();

    check(app.server.eventNames).deepEquals([r'$mp_click', r'$mp_rage_click', r'$mp_dead_click']);
  });

  test('screen views and leaves are recorded with the name of the screen', () async {
    await mixpanel.autocapture.trackScreenView('Home', properties: {'tab': 'recent'});
    await mixpanel.autocapture.trackScreenLeave('Home');
    await mixpanel.flush();

    check(app.server.eventNames).deepEquals([r'$mp_page_view', r'$mp_page_leave']);
    check(app.server.eventProperties.first)
      ..['current_page_title'].equals('Home')
      ..[r'$mp_autocapture'].equals(true)
      ..['tab'].equals('recent');
    check(app.server.eventProperties.last)
      ..['current_page_title'].equals('Home')
      ..[r'$mp_autocapture'].equals(true);
  });

  testWidgets('the official autocapture widget can wrap an app that uses this client', (tester) async {
    await tester.pumpWidget(MixpanelAutocaptureWidget(instance: mixpanel, child: const SizedBox()));

    check(tester.takeException()).isNull;
  });
}
