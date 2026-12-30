import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:path_provider/path_provider.dart';
import 'package:synchronized/synchronized.dart';

/// Keeps a copy of a client's data in a file, so that it survives a restart.
///
/// The data is a set of entries with a key each. The client holds them and is
/// the truth: the file is only read after [open]. From then on the client says
/// which entries changed, and [save] writes those or deletes the ones that are
/// gone. A save therefore costs the same however many entries there are.
class DesktopStorage {
  DesktopStorage(
    String token, {
    required this._encode,
    required this._keys,
    required this._log,
  }) : _name = 'mixpanel_$token';

  /// One box per token.
  final String _name;

  /// What the box should hold for a key, or `null` if that entry is gone.
  final String? Function(Object key) _encode;

  /// The keys of every entry the client has.
  final Iterable<Object> Function() _keys;

  final void Function(String message) _log;

  /// `null` when storage is unavailable. Nothing is saved then.
  Box<String>? _box;

  /// The keys whose entries changed since the last save.
  final _changed = <Object>{};

  /// Whether the box may differ from the client in more than [_changed], so
  /// the next save compares all of it.
  bool _outOfSync = false;

  Future<void>? _pendingSave;
  final _lock = Lock();

  /// Opens the file. If that fails, the client's data stays in memory only.
  Future<void> open() async {
    try {
      _box = await _openBox();
    } catch (error) {
      // Another running copy of the app has the file locked, for example.
      debugPrint('Mixpanel: storage is unavailable, events are kept in memory only: $error');
    }
  }

  /// Whether nothing was ever saved here, as when the app runs for the first
  /// time. `false` when storage is unavailable, because it can't be known then.
  bool get isNew => _box?.isEmpty ?? false;

  /// The saved entries. Number keys come first and in order.
  Map<dynamic, String> read() => _box?.toMap() ?? {};

  /// Makes the next [save] write the entry of [key], or delete it if it is gone.
  void markChanged(Object key) => _changed.add(key);

  /// Makes the next [save] remove or replace whatever differs from the client's
  /// data, for example entries that it couldn't read.
  void markOutOfSync() => _outOfSync = true;

  /// Writes the entries that changed since the last save. Calls made in a burst
  /// share one write, and writes never overlap.
  Future<void> save() => _pendingSave ??= Future.microtask(
    () => _lock.synchronized(() async {
      _pendingSave = null; // Later changes need a write of their own.
      var keys = {..._changed};
      _changed.clear();
      if (_box == null) return;

      try {
        if (!_box!.isOpen) {
          // The app closed every box, ours included, with `Hive.close()`.
          _box = await _openBox();
          _outOfSync = true;
        }
        final box = _box!;
        if (_outOfSync) keys = {...box.keys.cast(), ..._keys()};

        final entries = {for (final key in keys) key: _encode(key)};
        await box.putAll({
          for (final MapEntry(:key, :value) in entries.entries)
            if (value != null && value != box.get(key)) key: value,
        });
        await box.deleteAll([
          for (final MapEntry(:key, :value) in entries.entries)
            if (value == null) key,
        ]);
        _outOfSync = false;
      } catch (error) {
        _outOfSync = true;
        _log('could not save data: $error');
      }
    }),
  );

  /// The path is passed here and not to `Hive.init`, which is left to the app
  /// in case it uses Hive too.
  Future<Box<String>> _openBox() async {
    final path = (await getApplicationSupportDirectory()).path;
    try {
      return await Hive.openBox(_name, path: path);
    } on HiveError catch (error) {
      // Hive repairs a damaged file itself, unless the damage is at the very
      // start. Nothing can be read then, so start again with an empty file.
      debugPrint('Mixpanel: could not read saved data: $error');
      await Hive.deleteBoxFromDisk(_name, path: path);
      return Hive.openBox(_name, path: path);
    }
  }
}
