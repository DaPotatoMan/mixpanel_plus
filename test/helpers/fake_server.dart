import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart';
import 'package:http/testing.dart';
import 'package:mixpanel_plus/src/http_api.dart';

/// What Mixpanel answers when it takes a batch.
Response accepted() => Response('{"status": 1, "error": null}', 200);

/// Stands in for Mixpanel. Records every upload, and accepts it unless
/// [onRequest] says otherwise.
///
/// It decides nothing itself. A test that needs Mixpanel to refuse a batch or
/// to be unreachable says so through [onRequest].
class FakeServer {
  final requests = <Request>[];

  /// What each of the [requests] carried.
  final batches = <List<Json>>[];

  /// Answers a request in place of [accepted].
  FutureOr<Response> Function(List<Json> batch)? onRequest;

  /// The HTTP client that reaches this server.
  late final Client client = MockClient((request) async {
    final data = utf8.decode(base64Decode(request.bodyFields['data']!));
    final batch = (jsonDecode(data) as List<dynamic>).cast<Json>();
    requests.add(request);
    batches.add(batch);
    return await onRequest?.call(batch) ?? accepted();
  });

  /// Everything sent to [endpoint], in the order it arrived. This includes
  /// what was refused.
  List<Json> sentTo(Endpoint endpoint) => [
    for (final (i, request) in requests.indexed)
      if (request.url.path == '/${endpoint.name}/') ...batches[i],
  ];

  List<String> get eventNames => [for (final event in sentTo(.track)) event['event'] as String];
  List<Json> get eventProperties => [for (final event in sentTo(.track)) event['properties'] as Json];

  /// The part of each profile update sent to [endpoint] that says what to
  /// change, without whose profile it is or when it was made.
  List<Json> operations(Endpoint endpoint) => [
    for (final update in sentTo(endpoint))
      {
        for (final MapEntry(:key, :value) in update.entries)
          if (!_profileOwnerFields.contains(key)) key: value,
      },
  ];

  static const _profileOwnerFields = {
    r'$token',
    r'$time',
    r'$distinct_id',
    r'$user_id',
    r'$device_id',
    r'$group_key',
    r'$group_id',
  };

  /// Forgets what was uploaded so far.
  void clear() {
    requests.clear();
    batches.clear();
  }
}
