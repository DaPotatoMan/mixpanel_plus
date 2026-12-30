import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Collects what clients report during the current test, in place of printing
/// it.
List<String> captureWarnings() {
  final warnings = <String>[];
  final originalDebugPrint = debugPrint;
  debugPrint = (message, {wrapWidth}) => warnings.add(message!);
  addTearDown(() => debugPrint = originalDebugPrint);
  return warnings;
}
