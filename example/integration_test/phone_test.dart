import 'package:appdeck_sdk/appdeck_sdk.dart';
import 'package:appdeck_sdk/src/native.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _key = String.fromEnvironment('APPDECK_KEY');
const _server = String.fromEnvironment('APPDECK_SERVER', defaultValue: 'http://127.0.0.1:3201');

/// Runs on a real phone against a real AppDeck server. See the SDK's README, "Working on the SDK".
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const native = ChannelNative();
  setUpAll(() async {
    for (final f in ['install', 'config', 'events']) {
      await native.write(f, null);
    }
  });
  tearDown(AppDeck.reset);
  Future<void> start([Map<String, Object?> defaults = const {}]) =>
      AppDeck.init(publicKey: _key, server: _server, defaults: defaults);
  Dio api() {
    final dio = Dio(BaseOptions(baseUrl: _server, validateStatus: (_) => true));
    AppDeck.protect(dio);
    return dio;
  }

  test('registers, gets its config, and keeps its identity after a restart', () async {
    await start({'ads_enabled': true, 'only_here': 1});
    expect(await AppDeck.config.ready(timeout: const Duration(seconds: 15)), isTrue);
    final c = AppDeck.config;
    expect([c.getBool('ads_enabled'), c.getInt('ads_reward_minutes'), c.getInt('only_here')], [false, 20, 1]);
    expect(c.getJson<Map<String, dynamic>>('links'), {
      'help': ['a', 'b'],
    });
    final id = AppDeck.installId;
    final key = await native.key();
    // ignore: avoid_print
    print('PHONE ${await native.info()} secure chip: ${key.hardware}');
    AppDeck.reset();
    await start();
    expect(AppDeck.config.getInt('ads_reward_minutes'), 20, reason: 'saved on the phone');
    expect(await AppDeck.config.ready(timeout: const Duration(seconds: 15)), isTrue);
    expect(AppDeck.installId, id);
  });

  test('our API accepts its tokens, and refuses a request without one', () async {
    await start();
    final bare = await Dio(
      BaseOptions(baseUrl: _server, validateStatus: (_) => true),
    ).post<Object?>('/v1/extract', data: {'url': 'x'});
    expect(bare.statusCode, 401);
    // Not a video link, so the server answers at once, after it accepted the token.
    final all = await Future.wait([
      for (var i = 0; i < 8; i++) api().post<Object?>('/v1/extract', data: {'url': 'not a link ñ $i'}),
    ]);
    expect(all.map((r) => (r.data! as Map)['key']).toSet(), {'invalid_url'});
  });

  test('events and feedback arrive', () async {
    await start();
    AppDeck.analytics
      ..screen('home')
      ..log('video_saved', {'platform': 'kwai', 'ms': 850})
      ..setUserProperty('quality', 'best');
    await AppDeck.analytics.send();
    expect(AppDeck.analytics.waiting, 0);
    final id = await AppDeck.feedback.send(type: FeedbackType.problem, message: 'Test from the phone');
    await AppDeck.feedback.reply(id, 'One more thing');
    final mine = (await AppDeck.feedback.list()).first;
    expect([mine.id, mine.messages.single.text, mine.messages.single.fromTeam], [id, 'One more thing', false]);
  });

  test('a phone with a broken secure store goes on with a software key', () async {
    final key = await native.key(reset: true, software: true);
    expect(key.hardware, isFalse);
    await start();
    expect(await AppDeck.config.ready(timeout: const Duration(seconds: 15)), isTrue);
    await native.key(reset: true);
    await native.write('install', null);
  });
}
