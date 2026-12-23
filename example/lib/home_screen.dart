import 'package:appdeck_sdk/appdeck_sdk.dart';
import 'package:appdeck_sdk_example/main.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

/// An app's own API client. The one line that matters is `AppDeck.protect`.
Dio makeApi() {
  final dio = Dio(BaseOptions(baseUrl: appDeckServer, validateStatus: (_) => true));
  AppDeck.protect(dio);
  return dio;
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _api = makeApi();
  var _result = 'Press a button.';

  Future<void> _run(String name, Future<String> Function() work) async {
    setState(() => _result = '$name…');
    String text;
    try {
      text = await work();
    } on AppDeckException catch (e) {
      text = '${e.key}: ${e.message}';
    } on DioException catch (e) {
      text = '${e.message}';
    }
    if (mounted) setState(() => _result = text);
  }

  Future<String> _speed() async {
    final url = Uri.parse('$appDeckServer/v1/extract');
    await AppDeck.headersFor('POST', url, body: '{}');
    final watch = Stopwatch()..start();
    for (var i = 0; i < 20; i++) {
      await AppDeck.headersFor('POST', url, body: '{"url":"https://example.com/$i"}');
    }
    return 'One token takes ${(watch.elapsedMilliseconds / 20).toStringAsFixed(1)} ms on this phone.';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('AppDeck SDK')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _ConfigCard(),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () => _run('Video request', () async {
            final r = await _api.post<Object?>(
              '/v1/extract',
              data: {'url': 'https://www.tiktok.com/@scout2015/video/6718335390845095173'},
            );
            final body = r.data! as Map;
            return '${r.statusCode}: ${body['message'] ?? body['title']}';
          }),
          child: const Text('Send a request with a token'),
        ),
        FilledButton.tonal(onPressed: () => _run('Tokens', _speed), child: const Text('Measure tokens')),
        FilledButton.tonal(
          onPressed: () => _run('Event', () async {
            AppDeck.analytics.log('button_pressed', {'place': 'home'});
            await AppDeck.analytics.send();
            return 'Sent. ${AppDeck.analytics.waiting} events wait on the phone.';
          }),
          child: const Text('Send an event'),
        ),
        FilledButton.tonal(
          onPressed: () => _run('Feedback', () async {
            await AppDeck.feedback.send(type: FeedbackType.question, message: 'Hello from the example app');
            return '${(await AppDeck.feedback.list()).length} messages from this phone.';
          }),
          child: const Text('Send feedback'),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(padding: const EdgeInsets.all(16), child: Text(_result)),
        ),
      ],
    ),
  );
}

class _ConfigCard extends StatelessWidget {
  const _ConfigCard();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppDeck.config,
    builder: (context, _) => Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text(AppDeck.config.getString('welcome'), style: Theme.of(context).textTheme.titleMedium),
            for (final e in AppDeck.config.all.entries) Text('${e.key}: ${e.value}'),
            Text('Phone: ${AppDeck.installId ?? 'not registered yet'}'),
          ],
        ),
      ),
    ),
  );
}
