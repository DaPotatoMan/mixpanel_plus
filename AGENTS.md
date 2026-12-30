# Guide for AI agents

`mixpanel_plus` gives Flutter apps Mixpanel's official `mixpanel_flutter` API on every platform. On Windows and Linux, which the official SDK doesn't support, the same API runs on a Dart client in `lib/src/`.

## Read first

- [docs/architecture.md](docs/architecture.md): what each file does, and the rules that keep the client consistent.
- [docs/conventions.md](docs/conventions.md): how code and commits are written. Follow it for every change.
- [docs/testing.md](docs/testing.md): where tests go and how they are written. Follow it for every test.
- [docs/releasing.md](docs/releasing.md): how a version is published, and when the version number changes.

## Commands

```sh
flutter pub get
dart format .
dart analyze     # must report no issues
flutter test
flutter test --test-randomize-ordering-seed=random   # must pass in any order
```

## Rules that are easy to break

- Every public method of the official classes must be overridden in `lib/src/desktop_mixpanel.dart`. One that isn't calls a native plugin that doesn't exist on desktop. A test checks this.
- Change state before the first `await` in a method, so calls that aren't awaited still take effect in order.
- Use the official SDK's types and copy its behaviour. Read its source in the pub cache before you write our version of something.
- Never call `Hive.init`. The app may use Hive too.
- `lib/src/` only runs on Windows and Linux, so it can use `dart:io`. A web build must not contain it: `lib/mixpanel_plus.dart` reaches it through one conditional import, which gives web a stub. Never import from `src/` there in another way. A test checks this.
- The pubspec must resolve on Flutter 3.44, which has Dart 3.12. Check the SDK constraint of a dependency before you raise its version.
- Update `CHANGELOG.md` and the docs with the code. Commit or push only when asked.
- Never create or push a tag unless asked. A pushed tag like `v0.2.0` publishes that version to pub.dev, which can't be undone.
