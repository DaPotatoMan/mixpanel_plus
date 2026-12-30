import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart';
import 'package:http/retry.dart';
import 'package:mixpanel_plus/src/http_api.dart';

enum UploadResult {
  accepted,

  /// Mixpanel refused the data, so sending it again can't succeed.
  rejected,

  /// Mixpanel couldn't be reached or was busy, so the data is worth resending.
  failed,
}

/// Sends data to Mixpanel's HTTP API, and tells what became of it.
class DesktopUploader {
  DesktopUploader(Client client, {required this._log, String? serverUrl})
    : serverUrl = serverUrl ?? defaultServerUrl,
      _http = RetryClient(
        client,
        retries: 2,
        when: (response) => response.statusCode == 429 || response.statusCode >= 500,
        // Mixpanel asks for a backoff that starts at 2s, with jitter.
        delay: (attempt) => Duration(seconds: 2 << attempt, milliseconds: Random().nextInt(1000)),
      );

  /// Where the official SDK sends data when the app names no server.
  static const defaultServerUrl = 'https://api.mixpanel.com';

  static const _requestTimeout = Duration(seconds: 30);

  final Client _http;
  final void Function(String message) _log;

  String serverUrl;
  bool useIpForGeolocation = true;

  Future<UploadResult> post(Endpoint endpoint, List<Json> batch) async {
    try {
      final response = await _http
          .post(
            Uri.parse('$serverUrl/${endpoint.name}/?verbose=1&ip=${useIpForGeolocation ? 1 : 0}'),
            body: {'data': base64Encode(utf8.encode(jsonEncode(batch)))},
          )
          .timeout(_requestTimeout);

      final result = switch (response.statusCode) {
        200 => switch (jsonDecode(response.body)) {
          {'status': 1} => UploadResult.accepted,
          {'status': 0} => UploadResult.rejected,
          _ => UploadResult.failed,
        },
        400 || 413 => UploadResult.rejected,
        _ => UploadResult.failed,
      };
      _log('"${endpoint.name}" upload of ${batch.length} ${result.name} (${response.statusCode}): ${response.body}');
      return result;
    } catch (error) {
      _log('"${endpoint.name}" upload failed: $error');
      return .failed;
    }
  }
}
