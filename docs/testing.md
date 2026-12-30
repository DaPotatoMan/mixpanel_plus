# Testing

How tests are written in this package. For how code is written, see [conventions.md](conventions.md).

## Before you finish

```sh
flutter test
flutter test --test-randomize-ordering-seed=random   # the same tests, in another order
```

Both must pass. The second one finds tests that only pass because of what an earlier test left behind.

## Where tests go

```text
test/
├── mixpanel_plus_test.dart          Which implementation each platform gets.
├── official_sdk_parity_test.dart    What must stay the same as in the installed official SDK.
├── events_test.dart                 What an event holds: its required fields, timed events, property values.
├── super_properties_test.dart       Registering, replacing and removing super properties.
├── default_properties_test.dart     What every event says about the app, this library and the computer.
├── identity_test.dart               Anonymous users, identify, alias and reset.
├── people_test.dart                 User profile updates, and holding them until the user is known.
├── groups_test.dart                 Group membership and group profile updates.
├── opting_out_test.dart             What opting out deletes and stops, and opting in again.
├── automatic_events_test.dart       First launch, app updates and sessions.
├── autocapture_test.dart            Clicks and screens that the app reports.
├── feature_flags_test.dart          The fallbacks an app gets where flags aren't supported.
├── uploading_test.dart              Batches, the interval, the app leaving the front, upload settings.
├── upload_failures_test.dart        Being offline, retries, timeouts and rejected data.
├── storage_test.dart                Restarts, damaged or locked files, and an app that uses Hive too.
└── helpers/
    ├── test_app.dart                The app under test: its version, its computer, launching and fake time.
    ├── fake_server.dart             Stands in for Mixpanel and records uploads.
    ├── fake_native_plugin.dart      Stands in for the official SDK's native plugin and records its calls.
    ├── test_storage.dart            Gives each test an empty directory to save to.
    ├── warnings.dart                Collects what clients report, in place of printing it.
    └── other_copy.dart              A program that keeps the saved file open, like a second running copy of the app.
```

- **A file is about one behaviour,** named in the words of Mixpanel's docs. It is not about one class or one method: several classes work together for most behaviours, and a file per class would have to change whenever they are split differently.
- **A new behaviour gets a new file.** Add to an existing file only what its one-line description above already covers.
- **Helpers go in `test/helpers/`,** one per file, named for what they stand in for.

## What a test goes through

- **The official API, `DesktopMixpanel`, by default.** That is what apps call.
- **`DesktopClient` when the test has to wait for a save,** as before a restart, or runs on fake time. The official API returns `void` from many methods, so there is nothing to await.
- **Never the classes behind them.** `DesktopQueue`, `DesktopStorage` and the others change shape. What an app can observe shouldn't.
- **Nothing in `lib/` exists only for tests.** No `@visibleForTesting`, and no way in that skips what an app would go through. The one thing a test passes in is the HTTP client of `DesktopClient.load`, which is how Mixpanel's servers are replaced.

A test checks what came out: what was uploaded, what was saved, what a getter returns. It doesn't check which methods were called on the way.

### Fakes

Use the real thing where it is fast and gives the same result every time: tests write a real Hive file to a temporary directory, and uploads go through the real retry and timeout code. Use a fake for what a test can't have: Mixpanel's servers, the app's directory, native plugins.

- **A fake records and answers. It decides nothing.** `FakeServer` accepts every upload unless the test tells it what to answer through `onRequest`. Logic in a fake is logic that nothing tests.
- **No mocking library.** A mock is told which calls to expect, which ties the test to how the code is written today.
- **There is one fake per outside thing,** shared by all tests, not one per test file.

## Writing a test

### Name it as a sentence

A test name says what the package does and what comes of it: `keeps events while offline and sends them later`. Inside a `group`, the group and the test name read as one sentence: `timed events` + `a timed event gets its duration in seconds, once`.

A name that repeats a method name, like `track works`, says nothing about the behaviour. A method name belongs in a test name only when the test is about that method's own promise: `setFlushBatchSize stays within 1 and 50`.

### One behaviour per test

A test that checks three things fails for three reasons, and its name can only state one. Split it. Many short tests are better than a few long ones.

For the same behaviour with different inputs, write the test once and loop over the inputs outside it, so that each input is a test of its own with its own name:

```dart
for (final status in [429, 500, 503]) {
  test('backs off and resends the same event after a $status', () { ... });
}
```

### Keep it readable from top to bottom

```dart
test('unregistering removes one super property', () async {
  await mixpanel.registerSuperProperties({'region': 'eu', 'plan': 'free'});
  await mixpanel.unregisterSuperProperty('region');
  await mixpanel.track('opened');
  await mixpanel.flush();

  check(await mixpanel.getSuperProperties()).isNotNull().deepEquals({'plan': 'free'});
  check(app.server.eventProperties.single)
    ..['plan'].equals('free')
    ..not(.it()..containsKey('region'));
});
```

- **What happens comes first, then a blank line, then what is checked.** A test that has to check something in the middle, like "nothing was uploaded yet", does that and carries on.
- **Everything the reader needs is in the test.** `setUp` only creates the app, and the client when every test of the file starts with the same one. The events, users and options that a test is about are written in that test, even when the next test repeats them.
- **Repeat before you share.** A helper is right when it hides what doesn't matter to the test and its name says what it does, like `app.launch()`. It is wrong when the reader has to open it to understand the test.
- **No logic.** No `if`, and a loop only to build input, like a hundred events. A test with logic needs a test.
- **Write values that explain themselves.** `const Duration(milliseconds: 4999)` followed by `1` shows a limit of five seconds. An unexplained `4.24264068712` shows nothing.

### Assertions

Assertions use [`package:checks`](https://pub.dev/packages/checks). Don't use `expect` or matchers, so that there is one style to read.

| To check | Write |
|---|---|
| A value | `check(client.distinctId).equals('user-123')` |
| A list or map, by content | `check(server.eventNames).deepEquals(['opened'])` |
| A value inside JSON | `check(event)['plan'].equals('pro')` |
| A JSON value that is a list or map | `check(update)[r'$set'].isA<Json>().deepEquals({'plan': 'pro'})` |
| Several things about one value | A cascade: `check(event)..['a'].equals(1)..containsKey('b')` |
| That something is not so | `check(event).not(.it()..containsKey('region'))` |
| Every element | `check(updates).every(.it()..[r'$token'].equals('token'))` |
| A failing call | `await check(client.track('bad', {'value': Object()})).throws<JsonUnsupportedObjectError>()` |

- **`equals` compares with `==`.** Two lists or maps with the same content are not `==`, so compare them with `deepEquals`.
- **Go into JSON with `check(map)[key]`,** not `check(map[key])`. The first fails with the name of the key, and also when the key is missing.
- **`await` a check on a future.** One that isn't awaited can fail after the test has passed.
- **Check the exact value.** With fake time a duration is `2.5`, not "more than 0". A range passes for many wrong results.
- **Add `because:`** only when the failure wouldn't explain itself: `check(because: '$ours must override these', missing).isEmpty`.

`checks` is still a preview, at version 0.4. A new version can change its API, and `dart fix --apply` updates most uses.

## Time

- **No test waits for real time.** A `Future.delayed` in a test makes it slow, and makes it fail on a slow computer.
- **Use `app.launchWithFakeTime`** for anything with a timer or a duration: the upload interval, retries, timeouts, timed events, sessions. Its clock starts at `TestApp.startOfFakeTime` and only moves with `time.elapse(...)`.
- **Check both sides of a limit.** Elapse to just before it and check that nothing happened, then to it.
- **Fake time has no storage.** Writing to a file never completes there, so that app keeps everything in memory. A test that needs both a restart and a timer can't be written, and should be two tests.
- **Wait for an event, not for a guess.** After a call that isn't awaited, `await pumpEventQueue()` lets it finish. With fake time, `time.flushMicrotasks()` does.

## Tests don't share anything

- **Every test gets its own app:** `TestApp()` creates an empty directory, a server that has received nothing, and an app that is in front.
- **Whatever creates something cleans it up,** with `addTearDown` next to the line that created it. That also works when the test fails halfway.
- **Put back every global you change,** in the same way: `debugDefaultTargetPlatformOverride`, `debugPrint`.
- **Know what outlives a test.** The test binding keeps the app's lifecycle state, so `TestApp` resets it. `MixpanelPlus` keeps one client per token, so each of its tests uses a token of its own.
- **Tests pass in any order and alone.** If one fails only in the random-order run, it depends on another test. The run prints its seed: pass that number in place of `random` to get the same order again.
- **Don't skip a test without saying why.** A `skip:` names the issue that will remove it.

## Staying the same as the official SDK

[official_sdk_parity_test.dart](../test/official_sdk_parity_test.dart) runs the same calls through the installed `mixpanel_flutter` and through our classes, and compares:

- **Every public method is overridden.** One that isn't would call a native plugin that doesn't exist on Windows and Linux.
- **What the official SDK ignores, we ignore.** Each call in the list must reach neither the native plugin nor Mixpanel.
- **What the official SDK builds in Dart, we build the same.** Click events are compared property by property.

When you add or change a method of `DesktopMixpanel`:

1. Read the official method in the pub cache.
2. If it ignores some input, add that call to `ignoredCalls`.
3. If it builds an event in Dart, compare ours with it, like the click events.

Only the Dart half of the official SDK can be compared this way. What its Android and iOS code does (queueing, identity, automatic events) is copied by hand, and tested in the other files against what Mixpanel's docs say.

## When you change code

- **Fixing a bug:** write the test first and see it fail. Then fix the bug.
- **Adding a test for code that already works:** break that code once and see the test fail. A test that has never failed may be unable to.
- **Removing code** needs a test as much as adding it does.

## Finding what the tests miss

There is no coverage number to reach. A line can run in a test without anything checking what it did, so a high number proves little, and a required number invites tests written only to reach it.

**Coverage shows the lines that no test runs:**

```sh
flutter test --coverage    # writes coverage/lcov.info
```

**Breaking a line shows whether a test checks it.** Change the line, for example `<` to `<=`, run the tests of that behaviour, and put the line back. If no test fails, either add the test that does, or see that the change makes no difference an app could observe. `timeEvent('')` is one of those: nothing can ever track an event without a name, so its timer is never read.

## Where these rules come from

They follow what these projects and guides ask for. Where they disagree, the choice made here is in brackets.

- Flutter's [style guide](https://github.com/flutter/flutter/blob/master/docs/contributing/Style-guide-for-Flutter-repo.md) and [Writing effective tests](https://github.com/flutter/flutter/blob/master/docs/contributing/testing/Writing-Effective-Tests.md): one behaviour per test, no sleeps, no state shared between tests, `addTearDown`, repeat code in tests, no test-only code in the library. (Flutter also asks for no `setUp` at all. Here it may create the app, as the `test` package describes.)
- [Software Engineering at Google](https://abseil.io/resources/swe-book), chapters 12 and 13, and the Google Testing Blog ([behaviours, not methods](https://testing.googleblog.com/2014/04/testing-on-toilet-test-behaviors-not.html), [DAMP tests](https://testing.googleblog.com/2019/12/testing-on-toilet-tests-too-dry-make.html), [don't overuse mocks](https://testing.googleblog.com/2013/05/testing-on-toilet-dont-overuse-mocks.html), [coverage](https://testing.googleblog.com/2020/08/code-coverage-best-practices.html)): test through the public API, check state and not calls, prefer real code, then fakes, no logic in tests, no ideal coverage number. (bloc and Very Good Ventures require 100% coverage. Here there is no number.)
- The Dart team's [`test`](https://github.com/dart-lang/test/blob/master/pkgs/test/README.md) and [`checks`](https://github.com/dart-lang/test/blob/master/pkgs/checks/README.md) packages: random test order, `deepEquals` for collections, awaiting checks on futures.
- [Very Good Ventures](https://engineering.verygood.ventures/development/testing/testing_best_practices.md): test names that read as sentences with their group, and fresh objects for every test. (They and [Riverpod](https://github.com/rrousselGit/riverpod/blob/master/CONTRIBUTING.md) mirror `lib/` file by file. Here files follow behaviours, as in Flutter's own tests.)
