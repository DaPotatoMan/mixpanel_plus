## Unreleased

Windows and Linux:

* Events are now saved to disk and uploaded in batches, every 60 seconds by default. Previously each event was sent on its own and lost if the request failed.
* Added `MixpanelConfig.uploadInterval`.
* `flush()` now uploads queued events. Previously it did nothing.
* Fixed super properties: they are now added to events. Previously they were written to the user's profile instead.
* `reset()` now also clears super properties.

## 0.0.1

* TODO: Describe initial release.
