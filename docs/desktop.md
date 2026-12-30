# Windows and Linux

Mixpanel has no SDK for these platforms, so the package sends data to its [HTTP API](https://docs.mixpanel.com/reference/track-event) itself.

## What happens when you track an event

1. The event gets a timestamp, the current user, your super properties, a unique ID and [details of the app and the computer](feature-parity.md#properties-added-to-every-event).
2. It is added to a queue and saved to disk. `await track(...)` completes here.
3. Up to 60 seconds later, or when the app is no longer in front, the queue is uploaded in batches of 50.
4. Events are removed from the queue once Mixpanel accepts them.

For example, 100 `track()` calls in a row produce 2 requests.

## Uploading

| Setting | Value | Change it with |
|---|---|---|
| Upload interval | 60 seconds | `BasicMixpanel.init(uploadInterval: ...)` |
| Batch size | 50, the maximum | `setFlushBatchSize` |
| Queue size | 1,000 each for events, user profiles and group profiles | Fixed |
| Request timeout | 30 seconds, including retries | Fixed |

- The timer only runs while something is queued.
- The queue is also uploaded when the app's window loses focus or is minimised, as the official SDK does when an app goes to the background.
- Data left over from the last run is uploaded at launch, without waiting for the timer.
- When a queue is full, the oldest entries are dropped.

### Before the app closes

Nothing is uploaded at the moment the app closes, because it exits before a request could finish. What was tracked since the last upload goes out at the next launch. To send it sooner, call `flush()`, with a time limit so that a slow connection doesn't keep the app open:

```dart
await mixpanel.flush().timeout(const Duration(seconds: 3), onTimeout: () {});
```

## When an upload fails

| Problem | What happens |
|---|---|
| No connection, or no answer in time | Kept, and tried again at the next upload |
| Mixpanel is busy or down (429 or 5xx) | Tried again after about 2 and 4 seconds, then at the next upload |
| Mixpanel rejects the data | The batch is split until the bad entry is found. Only that entry is dropped. |
| Any other answer, such as a Wi-Fi login page | Kept, and tried again at the next upload |

A batch can occasionally be sent twice, for example when the connection drops before the answer arrives. Each event has an `$insert_id`, which Mixpanel uses to remove duplicates.

Mixpanel only accepts events from the last 5 days through this API. Events from a device that stays offline for longer won't appear in your reports.

To see uploads and errors in the console, call `mixpanel.setLoggingEnabled(true)`.

## Users

- Until `identify()` is called, events use a random ID that is kept across restarts.
- `identify()` links that earlier activity to the user. The user is remembered after a restart, and identifying them again does nothing.
- `reset()` forgets the user and super properties, and starts a new random ID. Call it when someone logs out. Queued events are still sent for the user who made them.
- `optOutTracking()` deletes everything that is queued, forgets the user and stops recording. If the user was identified, their profile is deleted from Mixpanel too, which can't be undone.
- `alias()` is uploaded right away.

## Storage

State is saved with [`hive_ce`](https://pub.dev/packages/hive_ce) in the file `mixpanel_<token>.hive`, in the app's [support directory](https://pub.dev/documentation/path_provider/latest/path_provider/getApplicationSupportDirectory.html). That is `C:\Users\<user>\AppData\Roaming\<company>\<app>` on Windows and `~/.local/share/<app ID>` on Linux. The file holds the user's ID, super properties, event timers, opt-out choice and unsent data.

Each save only writes what changed, so tracking an event takes the same time whether 1 or 1,000 events are queued.

- **It isn't encrypted.** Avoid putting secrets in event properties.
- **Only the first running copy of the app saves anything.** A second copy can't open the file while the first one is running. It keeps its events in memory, and starts as a new anonymous user who hasn't opted out, unless you pass `optOutTrackingDefault: true`.
- **If storage is unavailable**, events are kept in memory and lost when the app closes.
- **A damaged file is repaired at launch.** Everything that was written completely is kept. A file that can't be read at all is replaced with an empty one.
- **Your app can use Hive too.** The package never calls `Hive.init`. `Hive.close()` and `Hive.deleteFromDisk()` also close or delete the package's file. It is opened again, with everything that is still unsent, the next time something is saved.

## Property values

Text, numbers, booleans, `null`, lists and maps are sent as they are. `DateTime` is converted to UTC, without fractions of a second, and `Uri` to text. Any other type throws a `JsonUnsupportedObjectError`, and that event isn't tracked.
