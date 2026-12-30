# basic_mixpanel

Mixpanel's official Flutter SDK, plus support for Windows and Linux.

On Android, iOS, macOS and web you get the official [`mixpanel_flutter`](https://pub.dev/packages/mixpanel_flutter) SDK. On Windows and Linux, which it doesn't support, the same API runs on a Dart client built on Mixpanel's HTTP API.

## Install

Add to `pubspec.yaml`:

```yaml
dependencies:
  basic_mixpanel: ^0.0.1
```

## Usage

```dart
import 'package:basic_mixpanel/basic_mixpanel.dart';

final Mixpanel mixpanel = await BasicMixpanel.init(
  'YOUR_MIXPANEL_TOKEN',
  trackAutomaticEvents: true,
);

await mixpanel.identify('user_123');
await mixpanel.track('app_opened', properties: {'source': 'push'});
mixpanel.getPeople().set('plan', 'pro');
await mixpanel.flush();
```

`Mixpanel` is the official class, so [Mixpanel's Flutter docs](https://docs.mixpanel.com/docs/tracking-methods/sdks/flutter) apply, including the setup steps for web. Only the way you create it differs: use `BasicMixpanel.init` instead of `Mixpanel.init`.

`BasicMixpanel.init` takes the same options, with two different defaults:

- `serverURL` is Mixpanel's EU server, `https://api-eu.mixpanel.com`. For US projects, pass `https://api.mixpanel.com`.
- `config` ignores the browser's "Do Not Track" setting on web.

Requires iOS 15 and macOS 12 or later.

## Windows and Linux

- Events are saved to disk and uploaded in batches of up to 50 every 60 seconds. Change this with `BasicMixpanel.init(uploadInterval: ...)`.
- Events that can't be delivered are kept and retried, including after a restart. Up to 1,000 are kept; beyond that the oldest are dropped.
- `await mixpanel.track(...)` completes when the event is saved, not when it is uploaded. Call `flush()` to upload right away, for example before the app closes.
- Profile updates made before `identify()` are held until it is called.

Not supported on Windows and Linux:

- Feature flags: you always get the fallback value you pass in.
- Automatic events and automatic click capture. Calling `mixpanel.autocapture.trackClick(...)` and similar yourself does work.
