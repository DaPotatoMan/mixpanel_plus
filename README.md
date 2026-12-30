# mixpanel_plus

Mixpanel's official Flutter SDK, plus support for Windows and Linux.

On Android, iOS, macOS and web you get the official [`mixpanel_flutter`](https://pub.dev/packages/mixpanel_flutter) SDK. On Windows and Linux, which it doesn't support, the same API runs on a Dart client built on Mixpanel's HTTP API.

## Install

Add to `pubspec.yaml`:

```yaml
dependencies:
  mixpanel_plus: ^0.1.0
```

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

Requires Flutter 3.44, iOS 15 and macOS 12 or later.

## Windows and Linux

Events are saved to disk and uploaded in batches every 60 seconds, when the app is no longer in front, or when you call `flush()`. Events that can't be delivered are retried, including after a restart.

Feature flags and automatic click capture aren't supported. See [feature parity](docs/feature-parity.md) for the full comparison.

## Documentation

- [Feature parity](docs/feature-parity.md)
- [How Windows and Linux support works](docs/desktop.md)
- [Migrating from `basic_mixpanel` 0.0.2](docs/migration.md)
- [Architecture](docs/architecture.md), [conventions](docs/conventions.md) and [testing](docs/testing.md), for contributors
