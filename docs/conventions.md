# Conventions

How code is written in this package. For where code goes, see [architecture.md](architecture.md).

## Before you finish

```sh
dart format .
dart analyze     # must report no issues
flutter test
```

- Add a line to `CHANGELOG.md` for anything an app developer can notice.
- Update the docs that describe what you changed. `docs/architecture.md` lists every file.
- Commit messages follow [Conventional Commits](https://www.conventionalcommits.org), like `fix(desktop): ...`. Mark a breaking change with `!`.

## Design

### One job per class

A class has one reason to change, and a file holds one class or one small family of types. If you can't say what a class does without "and", split it.

| Class | Its one job |
|---|---|
| `DesktopMixpanel` and its parts | Translate the official API into client calls |
| `DesktopClient` | Decide what is recorded and when it is sent |
| `DesktopUser` | Know who the data belongs to |
| `DesktopQueue` | Keep what is waiting, in order and within its limit |
| `DesktopStorage` | Keep a copy on disk |
| `DesktopUploader` | Make one request and say what became of it |
| `DesktopDevice` | Describe the app, this library and the computer |
| `DesktopAutomaticEvents` | Decide which of the official SDK's automatic events happened |

Classes that do input or output (`DesktopStorage`, `DesktopUploader`, `DesktopDevice`) hold no state about users or events. Classes that hold state (`DesktopUser`, `DesktopQueue`, `DesktopAutomaticEvents`) do no input or output. `DesktopClient` connects the two.

### Write shared logic once

Before writing something, look for it. If two places need the same logic, move it to where both can use it:

- `ProfileOperation` builds `$set`, `$unset` and the rest for both `DesktopPeople` and `DesktopGroup`.
- `sendable` is the only place that knows which values Mixpanel accepts.
- `_isValid` is the only check for blank names.

Don't add a helper for something that is used once.

### Use the official SDK before writing our own

Apps get the official `mixpanel_flutter` types on every platform, so:

- **Use its types.** `Mixpanel`, `People`, `MixpanelGroup`, `FeatureFlags`, `Autocapture`, `ClickEvent` and `MixpanelFlagVariant` are never copied or wrapped.
- **Extend its classes** for Windows and Linux. Never change a method's parameters or return type.
- **Copy its behaviour where its code can't be called.** Every official method sends a message to the native plugin through a private channel, and its helpers are private, so their logic can't be reused. Our version then does what the official one does: the same event and property names, and the same input ignored. Read `mixpanel_flutter.dart` in the pub cache to check, don't go from memory.
- **Don't import from its `src/` folder.** That code can change in any release.

### Keep it simple

- Write the code the task needs. No options, parameters or layers for a future that may not come.
- Prefer a short function over a clever one. If a comment has to explain what the code does, rewrite the code.
- Make wrong states impossible to write: a type for each kind of value, `final` where nothing changes, private unless something else uses it.

## Dart

### Prefer modern Dart

The package's language version is Dart 3.12. Use a newer feature wherever it makes the code shorter and no harder to read:

| Feature | Use it for | Example |
|---|---|---|
| Dot shorthands | An enum value, a static member or a named constructor, where the line already shows which type is meant | `_enqueue(.track, ...)`, `return .failed`, `updatePeople(const .delete())` |
| Switch expressions and patterns | Choosing a value by type or shape, and taking JSON apart | `switch (value) { DateTime() => ..., Uri() => ..., _ => throw ... }` |
| Private named parameters | A named parameter that sets a private field | `DesktopUploader(client, {required this._log})` |
| Collection `if`, `for` and spreads | Building a map or list in one expression | `if (screen != null) ...{r'$screen_width': ...}` |

The older form stays where it reads better:

- **Keep the type name when the shorthand would be `.new`,** or when the reader can't tell the type from the line. Write `const Duration(seconds: 60)`, not `const .new(seconds: 60)`.

When the package requires a newer Dart, the same test applies to what it adds: use it if the code gets shorter and stays as clear. Primary constructors come with Dart 3.13. Use them from then on for a class whose constructor only stores its parameters or passes them to `super`.

### Pick the type that fits

| You have | Use | Example |
|---|---|---|
| A fixed set of values | `enum` | `Endpoint`, `UploadResult` |
| A JSON shape or a plain value that needs a name and its own constructors | Extension type | `ProfileOperation` |
| State that changes, or behaviour that belongs with it | Class | `DesktopUser`, `DesktopQueue` |
| Any JSON object | `Json` | |

Never pass an endpoint, an operation or a key around as a bare `String` or `Map` when it has a type.

### Extension types

An extension type gives a value a new type without wrapping it in an object, so it is free at run time. Use one when a `Map` or a primitive means something specific:

```dart
extension type const ProfileOperation._(Json json) {
  ProfileOperation.set(String property, dynamic value) : this._({r'$set': {property: value}});
}

client.updatePeople(.set('plan', 'pro'));
```

- Keep the main constructor private, and give named constructors for the valid forms. A caller then can't build an invalid one.
- Don't add `implements` for the wrapped type. That would let every `Map` method through.
- It is a compile-time check only. `is` and `as` see the wrapped value, so don't use one to tell values apart at run time.

### Reading JSON

Take saved or received JSON apart with one pattern, and check all of it before changing anything:

```dart
final {'endpoint': endpoint as String, 'data': data as Json} = jsonDecode(saved) as Json;
```

A missing key or a wrong type then throws before any field is set, so a damaged entry can't leave half-restored state. `DesktopUser.restore` shows the full form.

### Async

- **Change state before the first `await`.** The official API returns `void` from many methods, so apps don't await them. Calls still have to take effect in order.
- Mark a future that is deliberately not awaited with `unawaited(...)`.
- One thing at a time per resource. Saves and uploads each run behind a lock.

### Errors

- Storage and network failures never reach the app. Catch them where they happen, keep the data in memory, and report through the log.
- A mistake by the caller fails that call, at once. `sendable` throws on a value that can't be sent, before anything is queued.
- Catch only what you can act on. A bare `catch` needs a comment or an obvious reason.

### Names and comments

- Our classes that stand in for official ones are named `Desktop` plus the official name. A file is named after its class.
- Names say what a thing is in the words of Mixpanel's docs: event, profile, group, super property, distinct ID.
- A comment says why, not what. Document a member when its name doesn't say enough.
- Write for a reader who doesn't know the code: full sentences, plain words.

## Tests

- Test behaviour through `DesktopMixpanel` or `DesktopClient`, with `FakeServer` in place of Mixpanel and `TestStorage` in place of the app's directory. Internal classes change, behaviour shouldn't.
- A test name is a sentence about what the package does: "keeps events while offline and sends them later".
- A restart is `server.connect()` again. It reads the file from disk.
- Tests that fake the clock run without storage, because a file write never completes there.
- When you add a test for a fix, break the code once to see the test fail.
