import 'dart:convert';

import 'package:appdeck_sdk/appdeck_sdk.dart';
import 'package:appdeck_sdk/src/analytics.dart' show AnalyticsInternals;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakePhone phone;
  late FakeServer server;

  Future<void> start({Map<String, Object?> defaults = const {}, DateTime Function()? now, bool analytics = true}) =>
      AppDeck.init(
        publicKey: server.publicKey,
        defaults: defaults,
        native: phone,
        adapter: server,
        now: now,
        analyticsEnabled: analytics,
      );
  Dio own({Set<String>? hosts}) {
    final dio = Dio()..httpClientAdapter = server;
    AppDeck.protect(dio, hosts: hosts);
    return dio;
  }

  const api = AppDeck.defaultServer;

  setUp(() async {
    phone = FakePhone();
    server = await FakeServer.start();
  });
  tearDown(AppDeck.reset);

  group('tokens', () {
    test('many requests at once register the phone once, and each has its own token', () async {
      await start();
      final dio = own();
      final all = await Future.wait([
        for (var i = 0; i < 6; i++)
          dio.post<Object?>('$api/v1/extract', data: {'url': 'https://example.com/$i', 'ü': 'ñ'}),
      ]);
      expect(all.every((r) => r.statusCode == 200), isTrue);
      expect(server.count('/v1/installs'), 1);
      expect(server.seen.map((r) => r.token).toSet().length, server.seen.length);
      expect(AppDeck.installId, server.phones.keys.single);
    });

    test('the next start uses the same phone', () async {
      await start();
      await AppDeck.config.ready();
      AppDeck.reset();
      await start();
      expect(await AppDeck.config.ready(), isTrue);
      expect(server.count('/v1/installs'), 1);
      expect(phone.keysMade, 1);
    });

    test('no other address ever gets a token', () async {
      await start();
      final dio = own();
      await expectLater(dio.get<Object?>('https://cdn.example.com/video.mp4'), throwsA(isA<DioException>()));
      expect(server.seen.where((r) => r.host == 'cdn.example.com').single.token, isNull);
      expect(
        (await own(hosts: {'api.myshop.com'}).get<Object?>('https://api.myshop.com/orders?page=2')).statusCode,
        200,
      );
    });

    test('every kind of body is signed exactly as it is sent', () async {
      await start();
      final dio = own();
      final form = FormData.fromMap({
        'name': 'a',
        'file': MultipartFile.fromBytes([1, 2, 3], filename: 'a.bin'),
      });
      for (final data in <Object?>[
        null,
        'text',
        {
          'a': [1, 2],
        },
        [1, 2, 3],
        utf8.encode('raw'),
        form,
      ]) {
        final r = await dio.post<Object?>('$api/v1/x', data: data);
        expect(r.statusCode, 200, reason: '$data');
      }
      expect(server.at('/v1/x').elementAt(3).raw, '[1,2,3]');
      expect(server.at('/v1/x').last.raw, contains('a.bin'));
    });

    test('a wrong phone clock is corrected, for our requests too', () async {
      server.sendsDate = false;
      await start(now: () => DateTime.now().subtract(const Duration(hours: 5)));
      final dio = own()..options.validateStatus = (_) => true;
      expect((await dio.post<Object?>('$api/v1/extract', data: {'url': 'x'})).statusCode, 200);
      server.now = () => DateTime.now().add(const Duration(hours: 3));
      expect((await dio.post<Object?>('$api/v1/extract', data: {'url': 'y'})).statusCode, 200);
      final strict = own();
      server.now = DateTime.now;
      expect((await strict.post<Object?>('$api/v1/extract', data: {'url': 'z'})).statusCode, 200);
    });

    test('a phone the server forgot registers again', () async {
      await start();
      await AppDeck.config.ready();
      server.phones.clear();
      expect((await own().post<Object?>('$api/v1/extract', data: {'url': 'x'})).statusCode, 200);
      expect(server.count('/v1/installs'), 2);
      expect(phone.keysMade, 1);
    });

    test('a phone with a broken Keystore continues with another key', () async {
      phone.broken = true;
      await start();
      expect(await AppDeck.config.ready(), isTrue);
      expect(phone.software, isTrue);
      expect((await own().get<Object?>('$api/v1/x')).statusCode, 200);
    });

    test('headers can be made for a request without Dio', () async {
      await start();
      final h = await AppDeck.headersFor('post', Uri.parse('$api/v1/extract?a=1'), body: '{"url":"x"}');
      expect(h['X-App-Token']!.split('.').length, 5);
    });

    test('a refusal reaches the app as the server\'s own answer, a lost connection as a lost connection', () async {
      server.answers['/v1/installs'] = (_) => (403, {'key': 'app_paused', 'message': 'This app is paused for now.'});
      await start();
      await AppDeck.config.ready();
      expect(AppDeck.status.value.refusal?.key, 'app_paused');
      final r = await (own()..options.validateStatus = (_) => true).get<Object?>('$api/v1/x');
      expect([r.statusCode, (r.data! as Map)['message']], [403, 'This app is paused for now.']);
      server.offline = true;
      await expectLater(
        own().get<Object?>('$api/v1/x'),
        throwsA(isA<DioException>().having((e) => e.type, 'type', DioExceptionType.connectionError)),
      );
    });

    test('a wrong key is noticed while developing', () {
      expect(() => AppDeck.init(publicKey: 'sk_live_abc', native: phone), throwsArgumentError);
    });
  });

  group('remote config', () {
    test('defaults first, then the server, then the saved values while offline', () async {
      server.config['values'] = {
        'ads_enabled': false,
        'reward': 20,
        'rate': 1.5,
        'text': 'hi',
        'list': [
          1,
          {'a': 2},
        ],
        'wrong': 'word',
      };
      var told = 0;
      AppDeck.config.addListener(() => told++);
      final defaults = {'ads_enabled': true, 'only_here': 7, 'wrong': 3};
      final starting = start(defaults: defaults);
      await starting;
      expect(await AppDeck.config.ready(), isTrue);
      void check() {
        final c = AppDeck.config;
        expect(
          [
            c.getBool('ads_enabled', or: true),
            c.getInt('reward'),
            c.getDouble('rate'),
            c.getString('text'),
            c.getInt('only_here'),
          ],
          [false, 20, 1.5, 'hi', 7],
        );
        expect(c.getJson<List<dynamic>>('list'), [
          1,
          {'a': 2},
        ]);
        expect(c.getInt('wrong'), 3, reason: 'a value of the wrong type uses the default');
        expect(c.getString('nothing', or: 'x'), 'x');
      }

      check();
      expect(told, 1);
      await AppDeck.refresh();
      expect(told, 1, reason: 'the same values again are no news');
      AppDeck.reset();
      expect(AppDeck.config.getBool('ads_enabled', or: true), isTrue);
      server.offline = true;
      await start(defaults: defaults);
      check();
      expect(await AppDeck.config.ready(), isFalse);
    });

    test('a needed update stays needed offline until the app is updated', () async {
      server.config = {...server.config, 'update_required': true, 'min_version': '2.0.0', 'maintenance': 'Back soon'};
      await start();
      await AppDeck.config.ready();
      expect([AppDeck.status.value.updateRequired, AppDeck.status.value.maintenance], [true, 'Back soon']);
      AppDeck.reset();
      server.offline = true;
      await start();
      expect([AppDeck.status.value.updateRequired, AppDeck.status.value.maintenance], [true, null]);
      AppDeck.reset();
      phone.device = {...phone.device, 'version': '2.0.0'};
      await start();
      expect(AppDeck.status.value.isFine, isTrue);
    });
  });

  group('analytics', () {
    List<Map<String, dynamic>> events() => [
      for (final r in server.at('/v1/events')) ...(r.body!['events'] as List).cast<Map<String, dynamic>>(),
    ];

    test('events before the start count too, and leave in one package', () async {
      AppDeck.analytics
        ..screen('Splash')
        ..log('Download Done', {'platform': 'kwai', 'ms': 12, 'Is Wifi': true, 'nothing': null, 'odd': Object()})
        ..setUserProperty('plan', 'free');
      await start();
      AppDeck.analytics.screen('Splash');
      await AppDeck.analytics.send();
      expect(server.count('/v1/events'), 1);
      expect(events().map((e) => e['name']), ['screen_view', 'download_done', 'session_start']);
      expect(events()[1]['params'], {'platform': 'kwai', 'ms': 12, 'is_wifi': true});
      expect(server.at('/v1/events').single.body!['props'], {'plan': 'free'});
      AppDeck.analytics.setUserProperty('plan', 'free');
      await AppDeck.analytics.send();
      expect(server.count('/v1/events'), 1, reason: 'nothing new');
    });

    test('offline events survive a restart and keep their package id', () async {
      server.offline = true;
      await start();
      AppDeck.analytics.log('saved');
      await AppDeck.analytics.send();
      expect(AppDeck.analytics.waiting, 2);
      AppDeck.reset();
      server.offline = false;
      server.answers['/v1/events'] = (_) => (500, {});
      await start();
      await AppDeck.analytics.send();
      server.answers.remove('/v1/events');
      await AppDeck.analytics.send();
      final packages = server.at('/v1/events').toList();
      expect(packages[0].body, packages[1].body);
      expect(events().where((e) => e['name'] == 'saved').length, 2, reason: 'the same package twice');
      expect(AppDeck.analytics.waiting, 0);
    });

    test('a user who says no is not counted', () async {
      await start(analytics: false);
      AppDeck.analytics
        ..log('saved')
        ..setUserProperty('plan', 'free');
      await AppDeck.analytics.send();
      expect(server.count('/v1/events'), 0);
    });

    test('switching off while a package is leaving is safe', () async {
      await start();
      AppDeck.analytics.log('saved');
      final sending = AppDeck.analytics.send();
      AppDeck.analytics.setEnabled(false);
      await sending;
      expect(AppDeck.analytics.waiting, 0);
    });

    test('a phone that registers again sends its user properties again', () async {
      await start();
      AppDeck.analytics.setUserProperty('plan', 'premium');
      await AppDeck.analytics.send();
      AppDeck.analytics.log('one');
      await AppDeck.analytics.send();
      expect(server.at('/v1/events').last.body!['props'], isEmpty);
      server.phones.clear();
      AppDeck.analytics.log('two');
      await AppDeck.analytics.send();
      expect(server.at('/v1/events').last.body!['props'], {'plan': 'premium'});
    });

    test('time in the app is counted, and a short break is the same session', () async {
      var time = DateTime.now();
      server.now = () => time;
      await start(now: () => time);
      time = time.add(const Duration(seconds: 90));
      AppDeck.analytics.left();
      time = time.add(const Duration(minutes: 5));
      AppDeck.analytics.opened();
      time = time.add(const Duration(seconds: 10));
      AppDeck.analytics.left();
      time = time.add(const Duration(minutes: 31));
      AppDeck.analytics.opened();
      await AppDeck.analytics.send();
      await AppDeck.analytics.send();
      expect(events().map((e) => e['name']), ['session_start', 'app_use', 'app_use', 'session_start']);
      expect(events().where((e) => e['name'] == 'app_use').map((e) => (e['params'] as Map)['seconds']), [90, 10]);
    });

    group('the "still here" signal', () {
      late DateTime time;
      Iterable<Map<String, dynamic>> signals() =>
          server.at('/v1/events').map((r) => r.body!).where((b) => (b['events'] as List).isEmpty);
      Future<void> open() async {
        time = DateTime.now();
        server.now = () => time;
        await start(now: () => time);
        await AppDeck.analytics.send();
      }

      test('is sent while the app is open and quiet, not right after other news', () async {
        await open();
        AppDeck.analytics.beat();
        await AppDeck.analytics.send();
        expect(signals(), isEmpty);
        time = time.add(const Duration(minutes: 2));
        AppDeck.analytics.beat();
        await AppDeck.analytics.send();
        expect(signals().length, 1);
        expect(signals().single['props'], isEmpty);
      });

      test('comes at once on a return, after the news that the app was left', () async {
        await open();
        server.offline = true;
        time = time.add(const Duration(minutes: 1));
        AppDeck.analytics.left();
        await AppDeck.analytics.send();
        server.offline = false;
        time = time.add(const Duration(seconds: 20));
        AppDeck.analytics.opened();
        await Future<void>.delayed(Duration.zero);
        await AppDeck.analytics.send();
        final last = server.at('/v1/events').map((r) => (r.body!['events'] as List).map((e) => (e as Map)['name']));
        expect(last.toList().sublist(last.length - 2), [
          ['app_use'],
          isEmpty,
        ]);
      });

      test('never leaves later, after leaving, or without consent', () async {
        await open();
        time = time.add(const Duration(minutes: 2));
        server.offline = true;
        AppDeck.analytics.beat();
        await AppDeck.analytics.send();
        server.offline = false;
        await AppDeck.analytics.send();
        expect(signals(), isEmpty, reason: 'it was only true at that moment');
        AppDeck.analytics.left();
        await AppDeck.analytics.send();
        time = time.add(const Duration(minutes: 2));
        AppDeck.analytics.beat();
        await AppDeck.analytics.send();
        expect(signals(), isEmpty);
        AppDeck.analytics.setEnabled(false);
        AppDeck.analytics.opened();
        await Future<void>.delayed(Duration.zero);
        AppDeck.analytics.beat();
        await AppDeck.analytics.send();
        expect(signals(), isEmpty);
      });
    });
  });

  test('feedback is sent, listed and refused with a message to show', () async {
    await start();
    server.answers['/v1/feedback'] = (r) => r.method == 'GET'
        ? (
            200,
            {
              'items': [
                {
                  'id': 'fb_1',
                  'type': 'problem',
                  'message': 'Hi',
                  'rating': null,
                  'created_at': '2026-12-23T10:00:00Z',
                  'messages': [
                    {'at': '2026-12-23T11:00:00Z', 'from': 'team', 'text': 'Fixed'},
                  ],
                },
              ],
            },
          )
        : r.body!['email'] == 'bad'
        ? (422, {'key': 'invalid_email', 'message': 'This email address doesn\'t look right.'})
        : (200, {'id': 'fb_1'});
    expect(await AppDeck.feedback.send(type: FeedbackType.problem, message: 'Hi'), 'fb_1');
    expect((await AppDeck.feedback.list()).single.isAnswered, isTrue);
    await expectLater(
      AppDeck.feedback.send(type: FeedbackType.problem, message: 'Hi', email: 'bad'),
      throwsA(isA<AppDeckException>().having((e) => e.message, 'message', contains('email'))),
    );
  });

  test('without the phone part the app still runs on its defaults', () async {
    await AppDeck.init(publicKey: server.publicKey, defaults: {'a': true});
    expect(await AppDeck.config.ready(), isFalse);
    expect(AppDeck.config.getBool('a'), isTrue);
    AppDeck.analytics.log('x');
    await expectLater(AppDeck.feedback.list(), throwsA(isA<AppDeckException>()));
    await expectLater(AppDeck.headersFor('GET', Uri.parse(api)), throwsA(isA<AppDeckException>()));
  });

  testWidgets('the gate covers the app and keeps it alive', (tester) async {
    server.config = {...server.config, 'maintenance': 'Back soon'};
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: AppDeckGate(
          update: (_, s) => Text('update ${s.minVersion}'),
          maintenance: (_, s) => Text(s.maintenance!),
          child: const Text('app'),
        ),
      ),
    );
    expect(find.text('Back soon'), findsNothing);
    await tester.runAsync(() async {
      await start();
      await AppDeck.config.ready();
    });
    await tester.pump();
    expect(find.text('Back soon'), findsOneWidget);
    expect(find.text('app'), findsOneWidget);
    server.config = {...server.config, 'maintenance': null};
    await tester.runAsync(AppDeck.refresh);
    await tester.pump();
    expect(find.text('Back soon'), findsNothing);
    AppDeck.reset();
  });

  testWidgets('maintenance has its own screen, starts with a refused request and ends with Try again', (tester) async {
    final dio = Dio(BaseOptions(baseUrl: AppDeck.defaultServer, validateStatus: (_) => true))
      ..httpClientAdapter = server;
    await tester.pumpWidget(const MaterialApp(home: AppDeckGate(child: Text('app'))));
    await tester.runAsync(() async {
      await start();
      await AppDeck.config.ready();
      AppDeck.protect(dio);
      server.config = {...server.config, 'maintenance': ''};
      server.answers['/v1/extract'] = (_) => (503, {'key': 'maintenance', 'message': 'Soon'});
      expect((await dio.post<Object?>('/v1/extract', data: {'url': 'x'})).statusCode, 503);
      await AppDeck.refresh();
    });
    await tester.pump();
    expect(AppDeck.status.value.inMaintenance, isTrue);
    expect(find.textContaining('making some improvements'), findsOneWidget);

    server.config = {...server.config, 'maintenance': null};
    await tester.runAsync(() async {
      await tester.tap(find.text('Try again'));
      await AppDeck.refresh();
    });
    await tester.pump();
    expect(find.text('Try again'), findsNothing);
    expect(find.text('app'), findsOneWidget);
    AppDeck.reset();
  });
}
