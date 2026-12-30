import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Where clients save their data during a test, in place of the app's own
/// directory.
class TestStorage extends PathProviderPlatform {
  TestStorage._(this.directory);

  /// Starts the current test with an empty directory, deleted when it ends.
  factory TestStorage.install() {
    final storage = TestStorage._(Directory.systemTemp.createTempSync('basic_mixpanel_'));
    PathProviderPlatform.instance = storage;
    addTearDown(() async {
      // Stops saves that the test didn't wait for from opening the box again.
      storage.isAvailable = false;
      await Hive.close();
      storage.directory.deleteSync(recursive: true);
    });
    return storage;
  }

  final Directory directory;

  /// Set to `false` for an app that has nowhere to save to. Its clients keep
  /// everything in memory, which also works where time is faked.
  bool isAvailable = true;

  /// The file that holds the data of the client with [token].
  File file([String token = 'token']) => File('${directory.path}/mixpanel_$token.hive');

  @override
  Future<String?> getApplicationSupportPath() async => isAvailable ? directory.path : null;
}

/// Collects what clients report about their storage during the current test,
/// in place of printing it.
List<String> captureWarnings() {
  final warnings = <String>[];
  final originalDebugPrint = debugPrint;
  debugPrint = (message, {wrapWidth}) => warnings.add(message!);
  addTearDown(() => debugPrint = originalDebugPrint);
  return warnings;
}
