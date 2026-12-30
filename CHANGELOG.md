## Unreleased

The package now exposes the official `mixpanel_flutter` API on every platform.

**Breaking:**

* Create the client with `await BasicMixpanel.init(token, trackAutomaticEvents: true)`. It returns the official `Mixpanel` class.
* `MixpanelConfig` is gone. Pass `serverURL` to `init`, and call `setLoggingEnabled(true)` for logging.
* `setPeopleProp(name, value)` and `setPeopleProps(...)` are now `getPeople().set(name, value)`.
* `unregisterSuperProperties(...)` is gone. Call `unregisterSuperProperty(name)` for each one.
* Updated to `mixpanel_flutter` 3.x, which requires iOS 15 and macOS 12.
* Starting the app no longer opts the user back in to tracking after they opted out.

Windows and Linux:

* Events are now saved to disk and uploaded in batches, every 60 seconds by default. Previously each event was sent on its own and lost if the request failed.
* Data is saved with `hive_ce`, in the app's support directory. The package no longer depends on `shared_preferences`, and now depends on `hive_ce` and `path_provider`.
* `flush()` now uploads queued events. Previously it did nothing.
* The identified user is remembered after a restart.
* Added timed events, groups, opting out and the remaining profile operations.
* Profile updates made before `identify()` are held until it is called, like on other platforms.
* Every event now carries `$os_version`, `$app_version_string`, `$app_build_number`, `$screen_width`, `$screen_height`, `$manufacturer`, `$model`, `$wifi` and `$lib_version`, like on other platforms. The package now depends on `package_info_plus` for the app's version, and on `flutter_device_info_plus` for the computer's model and network.
* Queued events are also uploaded when the app's window loses focus or is minimised, like on other platforms.
* `optOutTracking()` deletes an identified user's profile from Mixpanel, like on other platforms. This can't be undone.
* `alias()` is uploaded right away, like on other platforms.
* Fixed super properties: they are now added to events. Previously they were written to the user's profile instead.
* Fixed `setPeopleProp` sending every value as text. `getPeople().set` keeps numbers and booleans.
* Anonymous ids now use the official SDK's format. Users who aren't logged in get a new anonymous id once, when they update.

## 0.0.1

* TODO: Describe initial release.
