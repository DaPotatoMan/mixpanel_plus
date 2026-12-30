import 'dart:async';
import 'dart:ui';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:mixpanel_plus/src/desktop_client.dart';
import 'package:mixpanel_plus/src/http_api.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'fake_server.dart';
import 'test_storage.dart';
import 'warnings.dart';

/// The app that uses the package during a test: its version, its computer,
/// where it saves and the server it uploads to.
class TestApp {
  /// Starts the current test with an app that has never run.
  TestApp() : _binding = TestWidgetsFlutterBinding.ensureInitialized(), storage = TestStorage.install() {
    // An app is in front when it starts. The binding outlives a test, so it
    // would otherwise still be where the last test left it.
    becomes(.resumed);
  }

  final TestWidgetsFlutterBinding _binding;
  final TestStorage storage;
  final server = FakeServer();

  /// The version of the app that [launch] starts.
  String version = '1.4.0';

  /// What the computer says it is connected through.
  String network = 'wifi';

  /// Starts the app and returns its client. Launching again is a restart: the
  /// new client reads what earlier ones saved.
  Future<DesktopClient> launch({
    Duration uploadInterval = const Duration(seconds: 60),
    bool optOutByDefault = false,
    bool trackAutomaticEvents = false,
    Json superProperties = const {},
    String? serverUrl = 'https://example.com',
  }) async {
    // Otherwise the new client would get the open box, without reading the file.
    await Hive.close();
    // No plugin answers for the app and its computer in a test.
    PackageInfo.setMockInitialValues(
      appName: 'Example',
      packageName: 'com.example.app',
      version: version,
      buildNumber: '7',
      buildSignature: '',
    );
    _binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter_device_info_plus'),
      (call) async => switch (call.method) {
        'getDeviceInfo' => {'manufacturer': 'LENOVO', 'model': '20XW0026US'},
        'getNetworkInfo' => {'connectionType': network},
        'getSensorInfo' => <String, dynamic>{},
        _ => null,
      },
    );
    return DesktopClient.load(
      token: 'token',
      serverUrl: serverUrl,
      uploadInterval: uploadInterval,
      optOutByDefault: optOutByDefault,
      trackAutomaticEvents: trackAutomaticEvents,
      superProperties: superProperties,
      client: server.client,
    );
  }

  /// When the clock of [launchWithFakeTime] starts.
  static final startOfFakeTime = DateTime.utc(2026);

  /// Launches the app and runs [body] with a clock that only moves when told
  /// to. It starts at [startOfFakeTime].
  ///
  /// Writing to a file never completes on such a clock, so this app has
  /// nowhere to save to and keeps everything in memory.
  void launchWithFakeTime(
    void Function(FakeAsync time, DesktopClient client) body, {
    Duration uploadInterval = const Duration(seconds: 60),
    bool trackAutomaticEvents = false,
  }) {
    storage.isAvailable = false;
    captureWarnings(); // The client reports that it can't save, which isn't worth printing.
    fakeAsync((time) {
      late DesktopClient client;
      unawaited(
        launch(uploadInterval: uploadInterval, trackAutomaticEvents: trackAutomaticEvents).then((value) => client = value),
      );
      time.flushMicrotasks();
      body(time, client);
    }, initialTime: startOfFakeTime);
  }

  /// Brings the app to the front (`resumed`) or takes it away from there.
  void becomes(AppLifecycleState state) => _binding.handleAppLifecycleStateChanged(state);
}
