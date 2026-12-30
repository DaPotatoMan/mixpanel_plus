import 'dart:io';

import 'package:hive_ce/hive_ce.dart';

/// Keeps the box named by the second argument open in the directory given by
/// the first, like another running copy of the app, until it is killed.
Future<void> main(List<String> arguments) async {
  await Hive.openBox<String>(arguments[1], path: arguments[0]);
  stdout.writeln('open');
  await Future<void>.delayed(const Duration(hours: 1));
}
