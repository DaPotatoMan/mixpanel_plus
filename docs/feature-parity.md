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
| Opting in and out | ⚠️ the user's profile isn't deleted |
| Batching, offline storage, retries | ✅ |
| Properties added to every event | ⚠️ no device model or manufacturer |
| Automatic events | ❌ |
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
| `optInTracking`, `hasOptedOutTracking` | ✅ | |
| `optOutTracking` | ⚠️ | See [Opting out](#opting-out). |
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
| `trackAutomaticEvents`, `featureFlags`, `autocaptureOptions` | ✅ | No effect |
| `config` | Web only | No effect |
| `uploadInterval` | No effect | ✅ |

## Differences in detail

### Opting out

Both delete events that haven't been sent, forget the user and stop recording. The Android, iOS and macOS SDKs also delete an identified user's profile from Mixpanel. Windows and Linux don't, because that can't be undone. To delete it, do so before opting out:

```dart
mixpanel.getPeople().deleteUser();
await mixpanel.flush();
mixpanel.optOutTracking();
```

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
| `$model`, `$manufacturer`, `$brand` | Not sent |
| `$carrier`, `$wifi`, `$radio` and other phone details | Not sent |

If your reports need a property that isn't sent, register it yourself:

```dart
await mixpanel.registerSuperProperties({r'$model': 'ThinkPad X1'});
```

`reset()` and `optOutTracking()` clear super properties, so register them again afterwards.

The official SDK also adds properties such as `$android_app_version` or `$ios_app_version` to each profile it updates. Windows and Linux add none.

### Automatic events

With `trackAutomaticEvents`, the official SDK records events such as the first app open, app updates and sessions. Windows and Linux don't record any, so track the ones you need yourself.

### Session replay event forwarding

The official SDK can pass events on to other Mixpanel packages through `MixpanelEventBridge`. Events tracked on Windows and Linux aren't passed on.
