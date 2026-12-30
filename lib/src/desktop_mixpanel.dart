import 'dart:async';
import 'dart:developer' as developer;

import 'package:clock/clock.dart';
import 'package:mixpanel_flutter/mixpanel_flutter.dart';
import 'package:mixpanel_plus/src/desktop_client.dart';
import 'package:mixpanel_plus/src/http_api.dart';

/// The official [Mixpanel] API, backed by [DesktopClient].
///
/// Every public method of the official classes must be overridden here. Any that
/// isn't calls the native plugin, which doesn't exist on Windows and Linux.
class DesktopMixpanel extends Mixpanel {
  DesktopMixpanel(this._client)
    : _people = DesktopPeople(_client),
      _featureFlags = DesktopFeatureFlags(_client.token),
      _autocapture = DesktopAutocapture(_client),
      super(_client.token);

  final DesktopClient _client;
  final DesktopPeople _people;
  final DesktopFeatureFlags _featureFlags;
  final DesktopAutocapture _autocapture;

  @override
  People getPeople() => _people;

  @override
  FeatureFlags getFeatureFlags() => _featureFlags;

  @override
  Autocapture get autocapture => _autocapture;

  @override
  void setServerURL(String serverURL) {
    if (_isValid('setServerURL', serverURL)) _client.serverUrl = serverURL;
  }

  @override
  void setLoggingEnabled(bool loggingEnabled) => _client.loggingEnabled = loggingEnabled;

  @override
  void setUseIpAddressForGeolocation(bool useIpAddressForGeolocation) => _client.useIpForGeolocation = useIpAddressForGeolocation;

  @override
  void setFlushBatchSize(int flushBatchSize) => _client.batchSize = flushBatchSize;

  @override
  Future<bool?> hasOptedOutTracking() async => _client.hasOptedOut;

  @override
  void optInTracking() => unawaited(_client.optIn());

  @override
  void optOutTracking() => unawaited(_client.optOut());

  @override
  Future<void> identify(String distinctId) async {
    if (_isValid('identify', distinctId)) await _client.identify(distinctId);
  }

  @override
  void alias(String alias, String distinctId) {
    if (!_isValid('alias', alias) || !_isValid('alias', distinctId) || alias == distinctId) return;
    unawaited(_client.track(r'$create_alias', {'alias': alias, 'distinct_id': distinctId}));
    // The official SDK doesn't leave an alias waiting for the next upload.
    unawaited(_client.flush());
  }

  @override
  Future<void> track(String eventName, {Map<String, dynamic>? properties}) async {
    if (_isValid('track', eventName)) await _client.track(eventName, properties);
  }

  @override
  Future<void> trackWithGroups(String eventName, Map<String, dynamic> properties, Map<String, dynamic> groups) =>
      track(eventName, properties: {...properties, ...groups});

  @override
  MixpanelGroup getGroup(String groupKey, dynamic groupID) => DesktopGroup(_client, groupKey, groupID);

  @override
  void setGroup(String groupKey, dynamic groupID) {
    if (!_isValid('setGroup', groupKey)) return;
    _setGroups(groupKey, [groupID]);
  }

  @override
  void addGroup(String groupKey, dynamic groupID) {
    if (!_isValid('addGroup', groupKey)) return;
    final groups = _groups(groupKey);
    if (!groups.contains(groupID)) _setGroups(groupKey, [...groups, groupID]);
  }

  @override
  void removeGroup(String groupKey, dynamic groupID) {
    if (!_isValid('removeGroup', groupKey)) return;
    final groups = _groups(groupKey);
    if (!groups.contains(groupID)) return;

    if (groups.length > 1) {
      _setGroups(groupKey, groups.where((group) => group != groupID).toList());
    } else {
      unawaited(unregisterSuperProperty(groupKey));
      _people.unset(groupKey);
    }
  }

  @override
  void deleteGroup(String groupKey, dynamic groupID) {
    if (_isValid('deleteGroup', groupKey)) unawaited(_client.updateGroup(groupKey, groupID, const .delete()));
  }

  /// The current user's groups are stored as a super property, so that they are
  /// added to every event, and on their profile.
  List<dynamic> _groups(String groupKey) => switch (_client.superProperties[groupKey]) {
    null => const [],
    final List<dynamic> groups => groups,
    final group => [group],
  };

  void _setGroups(String groupKey, List<dynamic> groups) {
    if (_client.hasOptedOut) return;
    unawaited(_client.registerSuperProperties({groupKey: groups}));
    _people.set(groupKey, groups);
  }

  @override
  Future<void> registerSuperProperties(Map<String, dynamic> properties) => _client.registerSuperProperties(properties);

  @override
  Future<void> registerSuperPropertiesOnce(Map<String, dynamic> properties) => _client.registerSuperPropertiesOnce(properties);

  @override
  Future<void> unregisterSuperProperty(String propertyName) async {
    if (_isValid('unregisterSuperProperty', propertyName)) await _client.unregisterSuperProperty(propertyName);
  }

  @override
  Future<Map<dynamic, dynamic>?> getSuperProperties() async => _client.superProperties;

  @override
  Future<void> clearSuperProperties() => _client.clearSuperProperties();

  @override
  void timeEvent(String eventName) {
    if (_isValid('timeEvent', eventName)) unawaited(_client.timeEvent(eventName));
  }

  @override
  Future<double?> eventElapsedTime(String eventName) async => _client.elapsedTime(eventName);

  @override
  Future<void> reset() => _client.reset();

  @override
  Future<String> getDistinctId() async => _client.distinctId;

  @override
  Future<void> flush() => _client.flush();
}

class DesktopPeople extends People {
  DesktopPeople(this._client) : super(_client.token);

  final DesktopClient _client;

  @override
  void set(String prop, dynamic to) => _update('set', prop, .set(prop, to));

  @override
  void setOnce(String prop, dynamic to) => _update('setOnce', prop, .setOnce(prop, to));

  @override
  void increment(String prop, double by) => _update('increment', prop, .add(prop, by));

  @override
  void append(String name, dynamic value) => _update('append', name, .append(name, value));

  @override
  void union(String name, List<dynamic> value) => _update('union', name, .union(name, value));

  @override
  void remove(String name, dynamic value) => _update('remove', name, .remove(name, value));

  @override
  void unset(String name) => _update('unset', name, .unset(name));

  @override
  void trackCharge(double amount, {Map<String, dynamic>? properties}) =>
      append(r'$transactions', {r'$amount': amount, r'$time': clock.now(), ...?properties});

  @override
  void clearCharges() => set(r'$transactions', const <dynamic>[]);

  @override
  void deleteUser() => unawaited(_client.updatePeople(const .delete()));

  void _update(String method, String prop, ProfileOperation operation) {
    if (_isValid('people $method', prop)) unawaited(_client.updatePeople(operation));
  }
}

class DesktopGroup extends MixpanelGroup {
  DesktopGroup(this._client, this._groupKey, this._groupId) : super(_client.token, _groupKey, _groupId);

  final DesktopClient _client;
  final String _groupKey;
  final dynamic _groupId;

  @override
  void set(String prop, String to) => _update('set', prop, .set(prop, to));

  @override
  void setOnce(String prop, String to) => _update('setOnce', prop, .setOnce(prop, to));

  @override
  void unset(String prop) => _update('unset', prop, .unset(prop));

  @override
  void remove(String name, dynamic value) => _update('remove', name, .remove(name, value));

  @override
  void union(String name, List<dynamic> value) => _update('union', name, .union(name, value));

  void _update(String method, String prop, ProfileOperation operation) {
    if (_isValid('group $method', prop)) unawaited(_client.updateGroup(_groupKey, _groupId, operation));
  }
}

/// Feature flags aren't supported on desktop, so callers get their fallbacks.
class DesktopFeatureFlags extends FeatureFlags {
  DesktopFeatureFlags(super.token);

  @override
  Future<bool> areFlagsReady() async => false;

  @override
  Future<MixpanelFlagVariant> getVariant(String flagName, MixpanelFlagVariant fallback) async => fallback;

  @override
  Future<dynamic> getVariantValue(String flagName, dynamic fallbackValue) async => fallbackValue;

  @override
  Future<bool> isEnabled(String flagName, bool fallbackValue) async => fallbackValue;

  @override
  Future<void> updateContext(Map<String, dynamic> context, {Map<String, dynamic>? options}) async {}

  @override
  Future<void> loadFlags() async {}

  @override
  Future<Map<String, MixpanelFlagVariant>> getAllVariants() async => {};
}

/// Automatic capture isn't supported on desktop, but these manual calls are.
class DesktopAutocapture extends Autocapture {
  DesktopAutocapture(this._client);

  final DesktopClient _client;

  @override
  Future<void> trackClick(ClickEvent clickEvent, {Map<String, dynamic>? properties}) =>
      _trackClick(r'$mp_click', clickEvent, properties);

  @override
  Future<void> trackRageClick(ClickEvent clickEvent, {Map<String, dynamic>? properties}) =>
      _trackClick(r'$mp_rage_click', clickEvent, properties);

  @override
  Future<void> trackDeadClick(ClickEvent clickEvent, {Map<String, dynamic>? properties}) =>
      _trackClick(r'$mp_dead_click', clickEvent, properties);

  @override
  Future<void> trackScreenView(String screenName, {Map<String, dynamic>? properties}) =>
      _trackScreen('trackScreenView', r'$mp_page_view', screenName, properties);

  @override
  Future<void> trackScreenLeave(String screenName, {Map<String, dynamic>? properties}) =>
      _trackScreen('trackScreenLeave', r'$mp_page_leave', screenName, properties);

  Future<void> _trackClick(String event, ClickEvent click, Map<String, dynamic>? properties) async {
    if (!_isValid('autocapture click', click.elementId) || !click.x.isFinite || !click.y.isFinite) return;
    // Like in the official SDK, these are only sent when the click has them:
    // a blank one is left out, and a property of the app can't stand in for it.
    final optional = {r'$el_tag_name': click.tagName, r'$attr-role': click.role, r'$elements': click.elements};
    await _client.track(event, {
      for (final MapEntry(:key, :value) in (properties ?? const <String, dynamic>{}).entries)
        if (!optional.containsKey(key)) key: value,
      r'$x': click.x.toInt(),
      r'$y': click.y.toInt(),
      r'$el_id': click.elementId,
      for (final MapEntry(:key, :value) in optional.entries)
        if (value != null && !_isBlank(value)) key: value,
      r'$mp_autocapture': true,
    });
  }

  Future<void> _trackScreen(String method, String event, String name, Map<String, dynamic>? properties) async {
    if (!_isValid(method, name)) return;
    await _client.track(event, {...?properties, 'current_page_title': name, r'$mp_autocapture': true});
  }
}

/// The official SDK ignores calls with a blank name and logs them, so do the same.
bool _isValid(String method, String value) {
  if (!_isBlank(value)) return true;
  developer.log('`$method` failed: a required value is blank', name: 'Mixpanel');
  return false;
}

bool _isBlank(String value) => value.trim().isEmpty;
