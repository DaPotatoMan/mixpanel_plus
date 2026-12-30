# Architecture

`MixpanelPlus.init` returns the official SDK where it has a native implementation, and our own on Windows and Linux. Both are the official `Mixpanel` type, so apps don't need to know which one they have.

```text
MixpanelPlus.init
├── Android, iOS, macOS, web ── Mixpanel (mixpanel_flutter)
└── Windows, Linux ──────────── DesktopMixpanel ── DesktopClient ─┬─ DesktopUser, DesktopQueue   its state
                                                                  ├─ DesktopStorage ──────────── a file on disk
                                                                  ├─ DesktopUploader ─────────── Mixpanel's HTTP API
                                                                  ├─ DesktopDevice ───────────── the app and the computer
                                                                  └─ DesktopAutomaticEvents ──── first launch, updates, sessions
```

## Files

```text
lib/
├── mixpanel_plus.dart          Picks the implementation. Re-exports the official API.
└── src/
    ├── desktop_instances.dart   One client per token. The only way in from `mixpanel_plus.dart`.
    ├── desktop_instances_stub.dart  What a web build gets in its place.
    ├── desktop_mixpanel.dart    The official API: Mixpanel, People, groups, flags, autocapture.
    ├── desktop_client.dart      What is recorded, and when it is uploaded.
    ├── desktop_user.dart        The user: IDs, opt-out choice, app version, super properties, timers, held updates.
    ├── desktop_queue.dart       What is waiting to be uploaded, in order and within its limit.
    ├── desktop_storage.dart     The saved file: opening, repairing and writing changes.
    ├── desktop_uploader.dart    One request to Mixpanel: retries, timeout and what the answer means.
    ├── desktop_device.dart      What every event says about the app, this library and the computer.
    ├── desktop_automatic_events.dart  The events nobody asks for: first launch, app updates and sessions.
    └── http_api.dart            What Mixpanel's HTTP API takes: endpoints, profile operations, values.
test/
├── *_test.dart                 One file per behaviour: events, identity, uploading, storage and so on.
└── helpers/                    The app under test, and what stands in for Mixpanel, the disk and native plugins.
example/                        A Windows and Linux app that shows the API. pub.dev shows its `main.dart`.
.github/workflows/
├── ci.yml                      Checks every push and pull request.
└── publish.yml                 Publishes the version of a pushed tag to pub.dev.
docs.json                       The name and sidebar of the documentation site.
docs/
├── index.mdx, feature-parity.mdx, desktop.mdx    The documentation site, for app developers.
└── architecture.md, conventions.md, testing.md, releasing.md   For contributors, read in the repository.
```

[testing.md](testing.md) lists every test file and says how tests are written.

Each class has one job, and [conventions.md](conventions.md) says how to keep it that way. In short:

- `initDesktop` keeps one client per token, because two would overwrite each other's saved events.
- `DesktopMixpanel` only translates calls.
- `DesktopClient` makes the decisions: what is recorded, for which user, and when it is sent.
- `DesktopUser` and `DesktopQueue` hold the state, and do no input or output.
- `DesktopAutomaticEvents` decides which automatic events happened, and hands them to the client like any other event.
- `DesktopStorage`, `DesktopUploader` and `DesktopDevice` do the input and output, and know nothing about users or events.

The tests go through `DesktopMixpanel` and `DesktopClient`, because that is how the other classes are used. One file compares them with the installed official SDK.

## Web builds

Everything in `lib/src/` needs `dart:io`, which a web build doesn't have. `mixpanel_plus.dart` therefore imports `desktop_instances.dart` conditionally: where `dart:io` exists it gets the real file, and on the web it gets `desktop_instances_stub.dart`, which has the same function and nothing behind it. The web build then contains none of the Windows and Linux client.

The stub is never called, because `MixpanelPlus.init` only asks for a desktop client on Windows and Linux.

pub.dev still lists the package as not ready for WebAssembly, because `mixpanel_flutter` imports `dart:io` itself.

## Why subclasses

The official SDK isn't built to be extended with more platforms: it calls its native plugin directly. The alternatives are worse:

- **Answering those calls on Windows** needs C++ code that passes them back to Dart, and depends on the SDK's internal message format.
- **Using `implements` instead of `extends`** crashes `MixpanelAutocaptureWidget`, which reads a private field of `Mixpanel`.

The cost is that every public method must be overridden. One that isn't calls the missing plugin and throws a `MissingPluginException`. A test in `official_sdk_parity_test.dart` compares our classes with the installed SDK's source to catch this.

## How the client stays consistent

- **State changes happen before the first `await`** in each method. Calls therefore take effect in order, even when the app doesn't await them. Keep it this way when adding methods.
- **Saves share one write** when many happen at once, and never overlap.
- **Uploads never overlap.** `flush()`, the timer and the upload when the app is no longer in front use the same lock.
- **Sent entries are removed by key, not position,** because the queue can change during a request.
- **There is one client per token.** `MixpanelPlus` keeps it, since two would overwrite each other's saved data.

## Storage

Each token has a [Hive](https://pub.dev/packages/hive_ce) box, `mixpanel_<token>`, in the app's support directory. Hive appends changes to the file, so a save costs the same however long the queue is.

| Key | Value |
|---|---|
| A number that counts up | One queued entry: `{"endpoint": "track", "data": {...}}` |
| `state` | Everything else: IDs, opt-out choice, super properties, event timers and held profile updates |

- **The box is only read at launch.** After that `DesktopUser` and `DesktopQueue` are the truth. `DesktopStorage` is told which keys changed, and the next save asks for those entries. It writes them, or deletes the ones that are gone.
- **Keys give the order.** New entries get a higher key than any before, and a queue is restored in key order.
- **Values are JSON text,** because Hive returns a saved map as `Map<dynamic, dynamic>`.
- **`Hive.init` is never called,** because the app may use Hive too. The path is passed to `openBox` instead.
- **The box can close at any time,** because the app's `Hive.close()` closes every box. A save reopens it, and then compares the whole box with the client's state in case the file was deleted or missed a change. The same happens after a save fails.
- **Without a box, everything stays in memory.** That is the case when the file is locked by another running copy of the app, and in tests that fake the clock, where a file write would never complete.

## Updating `mixpanel_flutter`

1. Raise the version in `pubspec.yaml` and run `flutter pub get`.
2. Run `dart analyze`. Errors in `desktop_mixpanel.dart` mean an official method changed its parameters.
3. Run `flutter test`. If "every public method of the official classes is overridden" fails, override the methods it lists. If another test in `official_sdk_parity_test.dart` fails, the official SDK now treats that call differently, and ours has to follow.
4. Update [feature-parity.mdx](feature-parity.mdx), including the version at the top.
