import 'dart:convert';

import 'package:basic_mixpanel/src/http_api.dart';

/// The data waiting to be uploaded, oldest first.
///
/// Every entry has a key, which is also its key in storage. Keys only grow, so
/// they give the order, also after a restart.
class DesktopQueue {
  DesktopQueue({required void Function(int key) onChanged}) : _onChanged = onChanged;

  /// The oldest entries of an endpoint are dropped beyond this, so a long
  /// offline period can't grow storage forever.
  static const maxSize = 1000;

  /// Called with the key of every entry that is added or removed.
  final void Function(int key) _onChanged;

  final _entries = {for (final endpoint in Endpoint.values) endpoint: <int, Json>{}};
  int _nextKey = 0;

  bool get isNotEmpty => _entries.values.any((entries) => entries.isNotEmpty);

  Iterable<int> get keys => _entries.values.expand((entries) => entries.keys);

  void add(Endpoint endpoint, Json data) {
    final entries = _entries[endpoint]!;
    entries[_nextKey] = data;
    _onChanged(_nextKey++);
    if (entries.length > maxSize) remove(endpoint, [entries.keys.first]);
  }

  /// The next entries of [endpoint] to upload, [count] at most, by key.
  Map<int, Json> oldest(Endpoint endpoint, int count) => Map.fromEntries(_entries[endpoint]!.entries.take(count));

  /// Entries are removed by key and not by position, because the queue can
  /// change while they are being uploaded.
  void remove(Endpoint endpoint, Iterable<int> keys) {
    for (final key in keys.toList()) {
      _entries[endpoint]!.remove(key);
      _onChanged(key);
    }
  }

  void clear() {
    for (final MapEntry(key: endpoint, value: entries) in _entries.entries) {
      remove(endpoint, entries.keys);
    }
  }

  /// What storage should hold for [key], or `null` if that entry is gone.
  String? encode(int key) {
    for (final MapEntry(key: endpoint, value: entries) in _entries.entries) {
      if (entries[key] case final data?) return jsonEncode({'endpoint': endpoint.name, 'data': data});
    }
    return null;
  }

  /// Puts back an entry that an earlier run saved with [encode].
  void restore(int key, String saved) {
    final {'endpoint': endpoint as String, 'data': data as Json} = jsonDecode(saved) as Json;
    _entries[Endpoint.values.byName(endpoint)]![key] = data;
    if (key >= _nextKey) _nextKey = key + 1;
  }
}
