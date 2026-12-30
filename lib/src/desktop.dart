import 'package:basic_mixpanel/src/base.dart';
import 'package:basic_mixpanel/src/desktop_shared.dart';

class MixpanelDesktop extends MixpanelBase<MixpanelAnalytics> {
  MixpanelDesktop.init(super.token, MixpanelConfig config)
    : super.init(
        sdk: .new(
          token: token,
          baseApiUrl: config.serverUrl,
          uploadInterval: config.uploadInterval,
        ),
      );

  @override
  identify(id) => use((sdk) => sdk.identify(id));

  @override
  alias(alias, distinctId) => track(
    r'$create_alias',
    properties: {'alias': alias, 'distinct_id': distinctId},
  );

  @override
  reset() => use((sdk) => sdk.reset());

  @override
  flush() => use((sdk) => sdk.flush());

  @override
  registerSuperProperties(props) => use((sdk) => sdk.registerSuperProperties(props));

  @override
  registerSuperPropertiesOnce(props) => use((sdk) => sdk.registerSuperPropertiesOnce(props));

  @override
  unregisterSuperProperty(prop) => use((sdk) => sdk.unregisterSuperProperties([prop]));

  @override
  unregisterSuperProperties(props) => use((sdk) => sdk.unregisterSuperProperties(props));

  @override
  clearSuperProperties() => use((sdk) => sdk.clearSuperProperties());

  @override
  setPeopleProp(prop, to) => use((sdk) => sdk.setPeopleProps({prop: to.toString()}));

  @override
  setPeopleProps(props) => use((sdk) => sdk.setPeopleProps(props));

  @override
  track(event, {properties = const {}}) => use((sdk) => sdk.track(event, properties));
}
