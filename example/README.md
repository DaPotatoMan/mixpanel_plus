# mixpanel_plus example

A Windows and Linux app that calls the most used parts of the API: tracking an event, identifying a user, updating their profile, uploading and opting out. The code is in [lib/main.dart](lib/main.dart).

## Run it

Pass the token of a Mixpanel project you can look at:

```sh
flutter run -d windows --dart-define=MIXPANEL_TOKEN=<your token>
```

Use `-d linux` on Linux. The app sends to Mixpanel's EU server, so a US project needs the `serverURL` line in `main.dart`.

Every upload is printed to the console. In Mixpanel, the events appear under **Events** within about a minute.

## Other platforms

The example only has Windows and Linux folders, because those are the platforms this package implements. On Android, iOS, macOS and web the same code runs on the official SDK. To try it there, run `flutter create --platforms=android,ios,macos,web .` in this folder.
