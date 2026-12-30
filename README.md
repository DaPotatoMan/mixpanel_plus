# basic_mixpanel

Minimal cross-platform Mixpanel wrapper for Flutter.

## Install

Add to `pubspec.yaml`:

```yaml
dependencies:
  basic_mixpanel: ^0.0.1
```

## Usage

```dart
import 'package:basic_mixpanel/basic_mixpanel.dart';

final mixpanel = Mixpanel.init(
  'YOUR_MIXPANEL_TOKEN',
  const MixpanelConfig(
    logging: false,
    serverUrl: 'https://api-eu.mixpanel.com',
  ),
);

await mixpanel.identify('user_123');
await mixpanel.track('app_opened', properties: {'source': 'push'});
await mixpanel.setPeopleProp('plan', 'pro');
await mixpanel.flush();
```

## API

- `identify(String id)`
- `alias(String alias, String distinctId)`
- `track(String event, {Map<String, dynamic> properties})`
- `setPeopleProp(String prop, dynamic to)`
- `registerSuperProperties(Map<String, dynamic> props)`
- `registerSuperPropertiesOnce(Map<String, dynamic> props)`
- `unregisterSuperProperty(String prop)`
- `unregisterSuperProperties(Iterable<String> props)`
- `clearSuperProperties()`
- `flush()`
- `reset()`

## Notes

- Default `serverUrl` is `https://api-eu.mixpanel.com`.
- This package loads native or desktop implementation automatically.

### Windows and Linux

Mixpanel has no native SDK for these platforms, so events go through its HTTP API:

- Events are saved to disk and uploaded in batches of up to 50 every 60 seconds. Change this with `MixpanelConfig(uploadInterval: ...)`.
- Events that can't be delivered are kept and retried, including after a restart. Up to 1,000 are kept; beyond that the oldest are dropped.
- `await mixpanel.track(...)` completes when the event is saved, not when it is uploaded. Call `flush()` to upload right away, for example before the app closes.
