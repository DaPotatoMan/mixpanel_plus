import 'dart:async';
import 'dart:convert';

import 'package:basic_mixpanel/src/desktop_client.dart';
import 'package:http/http.dart';
import 'package:http/testing.dart';

Response accepted() => Response('{"status": 1, "error": null}', 200);

/// Records uploads, and accepts them unless [onRequest] says otherwise.
class FakeServer {
  final requests = <Request>[];
  final batches = <List<Json>>[];
  FutureOr<Response> Function(List<Json> batch)? onRequest;

  /// Everything sent to [endpoint].
  List<Json> sentTo(String endpoint) => [
    for (final (i, request) in requests.indexed)
      if (request.url.path == '/$endpoint/') ...batches[i],
  ];
  List<String> get eventNames => [for (final event in sentTo('track')) event['event'] as String];
  List<Json> get eventProperties => [for (final event in sentTo('track')) event['properties'] as Json];

  void clear() {
    requests.clear();
    batches.clear();
  }

  /// Starts a client that shares storage with earlier ones, like an app restart.
  Future<DesktopClient> connect({
    Duration uploadInterval = const Duration(seconds: 60),
    bool optOutByDefault = false,
  }) => DesktopClient.load(
    token: 'token',
    serverUrl: 'https://example.com',
    uploadInterval: uploadInterval,
    optOutByDefault: optOutByDefault,
    client: MockClient((request) async {
      final data = utf8.decode(base64Decode(request.bodyFields['data']!));
      final batch = (jsonDecode(data) as List<dynamic>).cast<Json>();
      requests.add(request);
      batches.add(batch);
      return await onRequest?.call(batch) ?? accepted();
    }),
  );
}
