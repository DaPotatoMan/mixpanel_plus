# Architecture

`BasicMixpanel.init` returns the official SDK where it has a native implementation, and our own on Windows and Linux. Both are the official `Mixpanel` type, so apps don't need to know which one they have.

```text
BasicMixpanel.init
├── Android, iOS, macOS, web ── Mixpanel (mixpanel_flutter)
└── Windows, Linux ──────────── DesktopMixpanel ── DesktopClient ── Mixpanel's HTTP API
```

## Files

```text
lib/
├── basic_mixpanel.dart          Picks the implementation. Re-exports the official API.
└── src/
    ├── desktop_mixpanel.dart    The official API: Mixpanel, People, groups, flags, autocapture.
    └── desktop_client.dart      State, storage, queue, uploads and retries.
test/
├── basic_mixpanel_test.dart     Which implementation each platform gets.
├── desktop_mixpanel_test.dart   What each API method sends.
├── desktop_client_test.dart     Batching, failures, restarts, users and opting out.
└── src/fake_server.dart         Stands in for Mixpanel and records uploads.
```

`desktop_mixpanel.dart` only translates calls. Anything about state or networking belongs in `desktop_client.dart`.

## Why subclasses

The official SDK isn't built to be extended with more platforms: it calls its native plugin directly. The alternatives are worse:

- **Answering those calls on Windows** needs C++ code that passes them back to Dart, and depends on the SDK's internal message format.
- **Using `implements` instead of `extends`** crashes `MixpanelAutocaptureWidget`, which reads a private field of `Mixpanel`.

The cost is that every public method must be overridden. One that isn't calls the missing plugin and throws a `MissingPluginException`. A test compares our classes with the installed SDK's source to catch this.

## How the client stays consistent

- **State changes happen before the first `await`** in each method. Calls therefore take effect in order, even when the app doesn't await them. Keep it this way when adding methods.
- **Saves share one write** when many happen at once, and never overlap.
- **Uploads never overlap.** `flush()` and the timer use the same lock.
- **Sent entries are removed by identity, not position,** because the queue can change during a request.
- **There is one client per token.** `BasicMixpanel` keeps it, since two would overwrite each other's saved data.

## Updating `mixpanel_flutter`

1. Raise the version in `pubspec.yaml` and run `flutter pub get`.
2. Run `dart analyze`. Errors in `desktop_mixpanel.dart` mean an official method changed its parameters.
3. Run `flutter test`. If "overrides every public method of the official classes" fails, override the methods it lists.
4. Update [feature-parity.md](feature-parity.md), including the version at the top.
