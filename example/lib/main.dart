import 'dart:async';

import 'package:appdeck_sdk/appdeck_sdk.dart';
import 'package:appdeck_sdk_example/home_screen.dart';
import 'package:flutter/material.dart';

const appDeckKey = String.fromEnvironment('APPDECK_KEY');
const appDeckServer = String.fromEnvironment('APPDECK_SERVER', defaultValue: AppDeck.defaultServer);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppDeck.init(
    publicKey: appDeckKey,
    server: appDeckServer,
    defaults: {'ads_enabled': true, 'ads_reward_minutes': 15, 'welcome': 'Hello from the app'},
  );
  runApp(const ExampleApp());
}

class ExampleApp extends StatelessWidget {
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'AppDeck SDK',
    theme: ThemeData(colorSchemeSeed: const Color(0xFF3B5BFF)),
    navigatorObservers: [AppDeckObserver()],
    builder: (context, child) => AppDeckGate(
      update: (_, status) =>
          _Notice(title: 'Update needed', text: 'Please install version ${status.minVersion} or newer.'),
      maintenance: (_, status) => _Notice(title: 'Back soon', text: status.maintenance!),
      child: child!,
    ),
    home: const HomeScreen(),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            Text(title, style: Theme.of(context).textTheme.headlineSmall),
            Text(text, textAlign: TextAlign.center),
            TextButton(onPressed: () => unawaited(AppDeck.refresh()), child: const Text('Try again')),
          ],
        ),
      ),
    ),
  );
}
