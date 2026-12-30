import 'dart:async';
import 'dart:convert';

import 'package:basic_mixpanel/src/desktop_client.dart';
import 'package:basic_mixpanel/src/http_api.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:http/http.dart';
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';

Response accepted() => Response('{"status": 1, "error": null}', 200);

/// Records uploads, and accepts them unless [onRequest] says otherwise.
class FakeServer {
  final requests = <Request>[];
  final batches = <List<Json>>[];
  FutureOr<Response> Function(List<Json> batch)? onRequest;

  /// What the computer says it is connected through.
  String network = 'wifi';

  /// The version of the app that [connect] starts.
  String appVersion = '1.4.0';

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

  /// Starts a client that reads what earlier ones saved, like an app restart.
  Future<DesktopClient> connect({
    Duration uploadInterval = const Duration(seconds: 60),
    bool optOutByDefault = false,
    bool trackAutomaticEvents = false,
    Json superProperties = const {},
  }) async {
    // Otherwise the new client would get the open box, without reading the file.
    await Hive.close();
    // The app that is starting and its computer. No plugin answers for them in
    // a test.
    PackageInfo.setMockInitialValues(
      appName: 'Example',
      packageName: 'com.example.app',
      version: appVersion,
      buildNumber: '7',
      buildSignature: '',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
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
      serverUrl: 'https://example.com',
      uploadInterval: uploadInterval,
      optOutByDefault: optOutByDefault,
      trackAutomaticEvents: trackAutomaticEvents,
      superProperties: superProperties,
      client: MockClient((request) async {
        final data = utf8.decode(base64Decode(request.bodyFields['data']!));
        final batch = (jsonDecode(data) as List<dynamic>).cast<Json>();
        requests.add(request);
        batches.add(batch);
        return await onRequest?.call(batch) ?? accepted();
      }),
    );
  }
}
