import 'dart:async';

// `material_ui` replaces this library, but needs Flutter 3.47. This example
// also runs on Flutter 3.44, like the package.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:mixpanel_plus/mixpanel_plus.dart';

/// Your project's token, passed with `--dart-define=MIXPANEL_TOKEN=...`.
const token = String.fromEnvironment('MIXPANEL_TOKEN');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (token.isEmpty) {
    runApp(
      const MaterialApp(
        home: Scaffold(body: Center(child: Text('Run with --dart-define=MIXPANEL_TOKEN=<your token>'))),
      ),
    );
    return;
  }

  // Use this where Mixpanel's docs say `Mixpanel.init`. It returns the official
  // `Mixpanel` class on every platform.
  final mixpanel = await MixpanelPlus.init(
    token,
    trackAutomaticEvents: true,
    // The default is Mixpanel's EU server. For a US project, add:
    // serverURL: 'https://api.mixpanel.com',
  );
  // Prints every upload to the console.
  mixpanel.setLoggingEnabled(true);

  runApp(MaterialApp(home: ExamplePage(mixpanel: mixpanel)));
}

class ExamplePage extends StatefulWidget {
  const ExamplePage({required this.mixpanel, super.key});

  final Mixpanel mixpanel;

  @override
  State<ExamplePage> createState() => _ExamplePageState();
}

class _ExamplePageState extends State<ExamplePage> {
  Mixpanel get _mixpanel => widget.mixpanel;

  String _user = '';
  bool _optedOut = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _trackEvent() async {
    await _mixpanel.track('Button Clicked', properties: {'button': 'Track an event'});
    await _refresh('Tracked "Button Clicked". It is uploaded within 60 seconds.');
  }

  Future<void> _logIn() async {
    // Links what this user did before logging in to their ID.
    await _mixpanel.identify('user_123');
    _mixpanel.getPeople().set('plan', 'pro');
    await _refresh('Identified as user_123, and set "plan" on their profile.');
  }

  Future<void> _logOut() async {
    await _mixpanel.reset();
    await _refresh('Reset. The next events belong to a new anonymous user.');
  }

  Future<void> _sendNow() async {
    await _mixpanel.flush();
    await _refresh('Uploaded everything that was waiting.');
  }

  Future<void> _setOptedOut({required bool optedOut}) async {
    optedOut ? _mixpanel.optOutTracking() : _mixpanel.optInTracking();
    await _refresh(optedOut ? 'Opted out. Nothing is recorded until the user opts in.' : 'Opted in.');
  }

  /// Reads who events belong to now, and shows [message] about the last call.
  Future<void> _refresh([String? message]) async {
    final user = await _mixpanel.getDistinctId();
    final optedOut = await _mixpanel.hasOptedOutTracking() ?? false;
    if (!mounted) return;

    setState(() {
      _user = user;
      _optedOut = optedOut;
    });
    if (message != null) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('mixpanel_plus')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text('Events belong to: $_user'),
          const SizedBox(height: 16),
          FilledButton(onPressed: _trackEvent, child: const Text('Track an event')),
          const SizedBox(height: 8),
          FilledButton(onPressed: _logIn, child: const Text('Log in as user_123')),
          const SizedBox(height: 8),
          FilledButton(onPressed: _logOut, child: const Text('Log out')),
          const SizedBox(height: 8),
          FilledButton(onPressed: _sendNow, child: const Text('Send now')),
          SwitchListTile(
            title: const Text('Opted out of tracking'),
            value: _optedOut,
            onChanged: (optedOut) => _setOptedOut(optedOut: optedOut),
          ),
        ],
      ),
    );
  }
}
