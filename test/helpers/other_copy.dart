import 'dart:io';

import 'package:hive_ce/hive_ce.dart';

/// Keeps the Hive file given as the argument open, like another running copy
/// of the app, until it is killed. Run as a program of its own, because a file
/// is only locked against other processes.
Future<void> main(List<String> arguments) async {
  final file = File(arguments.single);
  final name = file.uri.pathSegments.last.replaceFirst('.hive', '');
  await Hive.openBox<String>(name, path: file.parent.path);
  stdout.writeln('open');
  await Future<void>.delayed(const Duration(hours: 1));
}
