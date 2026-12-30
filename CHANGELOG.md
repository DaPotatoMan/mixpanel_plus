## 0.1.1

* The licence file has the standard MIT text, so that pub.dev recognises it. The licence itself is the same.
* Web builds no longer contain the Windows and Linux client, which they never used.

## 0.1.0

First release.

* Mixpanel's official `mixpanel_flutter` API on every platform. Create the client with `await MixpanelPlus.init(token, trackAutomaticEvents: true)`, which returns the official `Mixpanel` class.
* On Android, iOS, macOS and web, every call goes to the official SDK.
* On Windows and Linux, which the official SDK doesn't support, the same API runs on a Dart client built on Mixpanel's HTTP API. Events are saved to disk, uploaded in batches and retried, including after a restart. See [feature parity](https://docs.page/DaPotatoMan/mixpanel_plus/feature-parity) for what differs from the official SDK.
* `MixpanelPlus.init` takes the options of `Mixpanel.init` with the same defaults, and adds `uploadInterval` for Windows and Linux.
* Requires Flutter 3.44 or later.
