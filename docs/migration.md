# Migrating from `basic_mixpanel` 0.0.2

The package is now called `mixpanel_plus`, and uses the official `Mixpanel` class instead of its own.

## Requirements

iOS 15 and macOS 12 or later, because of `mixpanel_flutter` 3.x.

## Code changes

| Before | After |
|---|---|
| `basic_mixpanel` in `pubspec.yaml` | `mixpanel_plus` |
| `import 'package:basic_mixpanel/basic_mixpanel.dart';` | `import 'package:mixpanel_plus/mixpanel_plus.dart';` |
| `Mixpanel.init(token)` | `await MixpanelPlus.init(token, trackAutomaticEvents: true)` |
| `MixpanelConfig(serverUrl: url)` | `MixpanelPlus.init(..., serverURL: url)` |
| `MixpanelConfig(logging: true)` | `mixpanel.setLoggingEnabled(true)` |
| `setPeopleProp('plan', 'pro')` | `getPeople().set('plan', 'pro')` |
| `setPeopleProps({...})` | `getPeople().set(...)` for each property |
| `unregisterSuperProperties([...])` | `unregisterSuperProperty(...)` for each property |

`init` now has to be awaited before you track anything. `track`, `identify`, `alias`, `reset`, `flush` and the other super property methods keep their names. The EU server is still the default.

## Behaviour changes

On Android, iOS, macOS and web:

- **Opting out now lasts.** Previously every launch opted the user back in.

On Windows and Linux:

- **`await track()` means saved, not sent.** Call `flush()` to send right away.
- **Super properties are added to events.** Previously they were written to the user's profile, so you may find old ones there.
- **Profile values keep their type.** `setPeopleProp` sent everything as text. If you have reports on such a property, check them after updating, because it may now contain both text and numbers.
- **Profile updates wait for `identify()`.** Previously they created profiles for anonymous users.
- **Users who aren't logged in get a new anonymous ID once**, so they are counted as new users after the update.
- **Users stay logged in after a restart.** Call `reset()` when they log out.
- **With `trackAutomaticEvents: true`, every existing user sends `$ae_first_open` once** after the update, because nothing the earlier version saved is read.
