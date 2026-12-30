# Feature parity

Compares Windows and Linux with the official SDK, `mixpanel_flutter` 3.2.1. "Official SDK" means its behaviour on Android, iOS and macOS. Web uses Mixpanel's JavaScript library and can differ in ways not listed here.

✅ same behaviour · ⚠️ works, with a difference · ❌ not supported

Unsupported methods are safe to call. They do nothing or return your fallback value.

## At a glance

| Area | Windows and Linux |
|---|---|
| Events, super properties, timed events | ✅ |
| Users: `identify`, `alias`, `reset`, `getDistinctId` | ⚠️ `alias` differs from iOS and macOS |
| User profiles, including revenue | ✅ |
| Groups and group profiles | ✅ |
| Opting in and out | ✅ |
| Batching, offline storage, retries | ✅ |
| Properties added to every event | ⚠️ no carrier or radio |
| Automatic events | ⚠️ no crashes or purchases, and a session ends when the window loses focus |
| Automatic click capture | ❌ manual calls work |
| Feature flags | ❌ fallback values only |
| Session replay event forwarding | ❌ |

## By method

### `Mixpanel`

| Method | Status | Notes |
|---|---|---|
| `track`, `trackWithGroups` | ✅ | |
| `timeEvent`, `eventElapsedTime` | ✅ | |
| `registerSuperProperties`, `registerSuperPropertiesOnce` | ✅ | |
| `unregisterSuperProperty`, `clearSuperProperties`, `getSuperProperties` | ✅ | |
| `identify`, `getDistinctId`, `reset` | ✅ | |
| `alias` | ⚠️ | Only creates the alias, like Android and as Mixpanel's Flutter docs describe. iOS and macOS also identify the user. |
| `setGroup`, `addGroup`, `removeGroup`, `getGroup`, `deleteGroup` | ✅ | |
| `optInTracking`, `optOutTracking`, `hasOptedOutTracking` | ✅ | |
| `flush` | ✅ | |
| `setFlushBatchSize` | ✅ | 1 to 50. |
| `setServerURL`, `setLoggingEnabled`, `setUseIpAddressForGeolocation` | ✅ | Not saved, so call them after each `init`. |

### `People`

| Method | Status |
|---|---|
| `set`, `setOnce`, `unset` | ✅ |
| `increment`, `append`, `union`, `remove` | ✅ |
| `trackCharge`, `clearCharges` | ✅ |
| `deleteUser` | ✅ |

As in the official SDK, updates made before `identify()` are held until it is called. An app that never calls it creates no profiles.

### `MixpanelGroup`

| Method | Status |
|---|---|
| `set`, `setOnce`, `unset`, `remove`, `union` | ✅ |

### `Autocapture`

| Method | Status | Notes |
|---|---|---|
| `trackClick`, `trackRageClick`, `trackDeadClick` | ✅ | |
| `trackScreenView`, `trackScreenLeave` | ✅ | |
| `MixpanelAutocaptureWidget` | ❌ | Shows its child and captures nothing. |

### `FeatureFlags`

| Method | Status | Returns |
|---|---|---|
| `getVariant`, `getVariantValue`, `isEnabled` | ❌ | Your fallback |
| `getAllVariants` | ❌ | An empty map |
| `areFlagsReady` | ❌ | `false` |
| `loadFlags`, `updateContext` | ❌ | Nothing |

### `BasicMixpanel.init`

| Option | Android, iOS, macOS, web | Windows and Linux |
|---|---|---|
| `serverURL`, `superProperties`, `optOutTrackingDefault` | ✅ | ✅ |
| `trackAutomaticEvents` | ✅ | ⚠️ See [automatic events](#automatic-events) |
| `featureFlags`, `autocaptureOptions` | ✅ | No effect |
| `config` | Web only | No effect |
| `uploadInterval` | No effect | ✅ |

## Differences in detail

### Uploading

| | Official SDK | Windows and Linux |
|---|---|---|
| Upload interval | 60 seconds | 60 seconds, set with `uploadInterval` |
| Upload when the app is no longer in front | Yes | Yes |
| Unsent events survive a restart | Yes | Yes, uploaded at the next launch |

A desktop app that is closed exits at once, so nothing is uploaded at that moment. This is the same on macOS. See [Windows and Linux](desktop.md#before-the-app-closes) for how to upload before closing, and for limits and retries.

### Properties added to every event

| Property | Windows and Linux |
|---|---|
| `mp_lib` | `flutter` |
| `$lib_version` | The version of `basic_mixpanel`. The official SDK sends the version of `mixpanel_flutter`. |
| `$os` | `Windows` or `Linux` |
| `$os_version` | The system's own description, like `"Windows 11 Pro" 10.0 (Build 26100)` |
| `$app_version_string`, `$app_build_number` | From the `version` in your app's `pubspec.yaml` |
| `$screen_width`, `$screen_height` | The first screen, in logical pixels as on iOS and macOS. Android sends physical pixels. |
| `$manufacturer`, `$model` | As the computer's firmware names them, like `LENOVO` and `20XW0026US` |
| `$wifi` | Whether the computer is on Wi-Fi. Read when the app starts and each time it comes back to the front. The official SDK is told of every change. |
| `$carrier`, `$radio` | Not sent, because a computer has no mobile network. macOS doesn't send them either. |
| `$brand`, `$has_nfc` and other phone details | Not sent |

If your reports need a property that isn't sent, register it yourself:

```dart
await mixpanel.registerSuperProperties({r'$brand': 'ThinkPad'});
```

`reset()` and `optOutTracking()` clear super properties, so register them again afterwards.

The official SDK also adds properties such as `$android_app_version` or `$ios_app_version` to each profile it updates. Windows and Linux add none.

### Automatic events

With `trackAutomaticEvents`, the official SDK records the events below.

| Event | Windows and Linux |
|---|---|
| `$ae_first_open` | ✅ Recorded at the first launch, which is when nothing has been saved yet. Like iOS and macOS, it also sets `$ae_first_app_open_date` once on the user's profile. |
| `$ae_updated` | ✅ Recorded when the `version` in your app's `pubspec.yaml` is later than at any earlier launch, with the new one as `$ae_updated_version`. |
| `$ae_session` | ✅ Recorded when the app's window loses focus or is minimised after 10 seconds or more in front, with the time in seconds as `$ae_session_length`. It also adds to `$ae_total_app_sessions` and `$ae_total_app_session_length` on the user's profile. |
| `$ae_crashed` on Android, `$ae_iap` on iOS and macOS | ❌ Track them yourself if you need them. |

The first two are recorded during `init`, after its `superProperties` are registered, and uploaded right away. An app that turns `trackAutomaticEvents` on later doesn't get `$ae_first_open` for its existing users.

A session is the time the window has focus, so switching to another window ends it and coming back starts a new one. This is the same on macOS. A session that is still running when the app is closed is lost, because the app exits before it can be saved.

Nothing is recorded for a user who has opted out.

### Session replay event forwarding

The official SDK can pass events on to other Mixpanel packages through `MixpanelEventBridge`. Events tracked on Windows and Linux aren't passed on.
