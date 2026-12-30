# mixpanel_plus

Mixpanel's official Flutter SDK, plus support for Windows and Linux.

| Platform | What runs |
|---|---|
| Android, iOS, macOS, web | The official [`mixpanel_flutter`](https://pub.dev/packages/mixpanel_flutter) SDK, unchanged |
| Windows, Linux | The same API, on a Dart client built on Mixpanel's HTTP API |

**[Read the documentation](https://docs.page/DaPotatoMan/mixpanel_plus)**

## Install

```sh
flutter pub add mixpanel_plus
```

Requires Flutter 3.44, iOS 15 and macOS 12 or later.

## Usage

```dart
import 'package:mixpanel_plus/mixpanel_plus.dart';

WidgetsFlutterBinding.ensureInitialized();
final Mixpanel mixpanel = await MixpanelPlus.init(
  'YOUR_MIXPANEL_TOKEN',
  trackAutomaticEvents: true,
);

await mixpanel.identify('user_123');
await mixpanel.track('app_opened', properties: {'source': 'push'});
mixpanel.getPeople().set('plan', 'pro');
await mixpanel.flush();
```

`Mixpanel` is the official class, so [Mixpanel's Flutter docs](https://docs.mixpanel.com/docs/tracking-methods/sdks/flutter) apply, including the setup steps for web. Only the way you create it differs: use `MixpanelPlus.init` instead of `Mixpanel.init`.

`MixpanelPlus.init` takes the same options, with two different defaults:

- `serverURL` is Mixpanel's EU server, `https://api-eu.mixpanel.com`. For US projects, pass `https://api.mixpanel.com`.
- `config` ignores the browser's "Do Not Track" setting on web.

## Windows and Linux

Events are saved to disk and uploaded in batches every 60 seconds, when the app is no longer in front, or when you call `flush()`. Events that can't be delivered are retried, including after a restart.

Feature flags and automatic click capture aren't supported. Calling them is safe: they do nothing, or return your fallback value.

## Documentation

- [Getting started](https://docs.page/DaPotatoMan/mixpanel_plus): installing, creating the client and its options.
- [Feature parity](https://docs.page/DaPotatoMan/mixpanel_plus/feature-parity): what works on Windows and Linux, and what differs from the official SDK.
- [Windows and Linux](https://docs.page/DaPotatoMan/mixpanel_plus/desktop): how events are stored, uploaded, retried and linked to users.
- [Example app](example/): a Windows and Linux app that tracks, identifies, uploads and opts out.

## Contributing

Read [architecture](docs/architecture.md), [conventions](docs/conventions.md) and [testing](docs/testing.md) before you change code. [Releasing](docs/releasing.md) says how a version is published. Report bugs and ask for features in the [issue tracker](https://github.com/DaPotatoMan/mixpanel_plus/issues).
