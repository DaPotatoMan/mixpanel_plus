import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixpanel_flutter/codec/mixpanel_message_codec.dart';

/// Stands in for the native plugin of the official SDK, which doesn't exist in
/// a test. Records what the SDK passes on to it.
class FakeNativePlugin {
  /// Answers the official SDK until the current test ends.
  FakeNativePlugin.install() {
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
      ..setMockMethodCallHandler(_channel, (call) async {
        calls.add(call);
        return null;
      });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  }

  static const _channel = MethodChannel('mixpanel_flutter', StandardMethodCodec(MixpanelMessageCodec()));

  final calls = <MethodCall>[];
}
