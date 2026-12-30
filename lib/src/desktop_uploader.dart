import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart';
import 'package:http/retry.dart';

enum UploadResult {
  accepted,

  /// Mixpanel refused the data, so sending it again can't succeed.
  rejected,

  /// Mixpanel couldn't be reached or was busy, so the data is worth resending.
  failed,
}

/// Sends data to Mixpanel's HTTP API, and tells what became of it.
class DesktopUploader {
  DesktopUploader(Client client, {required this.serverUrl, required void Function(String message) log})
    : _log = log,
      _http = RetryClient(
        client,
        retries: 2,
        when: (response) => response.statusCode == 429 || response.statusCode >= 500,
        // Mixpanel asks for a backoff that starts at 2s, with jitter.
        delay: (attempt) => Duration(seconds: 2 << attempt, milliseconds: Random().nextInt(1000)),
      );

  static const _requestTimeout = Duration(seconds: 30);

  final Client _http;
  final void Function(String message) _log;

  String serverUrl;
  bool useIpForGeolocation = true;

  /// Sends [batch] to [endpoint], which is `track`, `engage` or `groups`.
  Future<UploadResult> post(String endpoint, List<Map<String, dynamic>> batch) async {
    try {
      final response = await _http
          .post(
            Uri.parse('$serverUrl/$endpoint/?verbose=1&ip=${useIpForGeolocation ? 1 : 0}'),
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
      _log('"$endpoint" upload of ${batch.length} ${result.name} (${response.statusCode}): ${response.body}');
      return result;
    } catch (error) {
      _log('"$endpoint" upload failed: $error');
      return .failed;
    }
  }
}
