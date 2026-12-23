import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'analytics.dart';
import 'api.dart';
import 'config.dart';
import 'exception.dart';
import 'feedback.dart';
import 'identity.dart';
import 'interceptor.dart';
import 'native.dart';
import 'server_clock.dart';
import 'status.dart';
import 'token_maker.dart';

/// The app's connection to AppDeck. Call [init] once at start; everything else may be used from anywhere.
abstract final class AppDeck {
  static const defaultServer = 'https://kwaisaverapi.invosplit.com';
  static const _file = 'config';

  static final config = AppDeckConfig();
  static final analytics = AppDeckAnalytics();
  static final feedback = AppDeckFeedback();
  static final _status = ValueNotifier(const AppDeckStatus());

  /// Whether an update is needed, maintenance is on, or the app was switched off.
  static ValueListenable<AppDeckStatus> get status => _status;

  static var _host = Uri.parse(defaultServer).host;
  static _Running? _running;
  static Completer<Identity> _identity = Completer();
  static Future<void>? _starting;

  /// The id the server gave this phone, or null before the first connection. Handy in support messages.
  static String? get installId => _running?.identity.installId;

  /// Starts AppDeck. It only reads small files, so it is quick; the server is asked in the background.
  /// It never throws because of the network or the phone, so the app always starts.
  ///
  /// [publicKey] comes from the app's "API keys" page and is safe to ship. [defaults] are the config values
  /// used until the server answered once.
  static Future<void> init({
    required String publicKey,
    Map<String, Object?> defaults = const {},
    String server = defaultServer,
    bool analyticsEnabled = true,
    Duration refreshEvery = const Duration(minutes: 15),
    @visibleForTesting AppDeckNative native = const ChannelNative(),
    @visibleForTesting HttpClientAdapter? adapter,
    @visibleForTesting DateTime Function()? now,
  }) {
    final maker = TokenMaker(publicKey);
    _host = Uri.parse(server).host;
    return _starting ??= _init(maker, defaults, server, analyticsEnabled, refreshEvery, native, adapter, now);
  }

  static Future<void> _init(
    TokenMaker maker,
    Map<String, Object?> defaults,
    String server,
    bool count,
    Duration refreshEvery,
    AppDeckNative native,
    HttpClientAdapter? adapter,
    DateTime Function()? now,
  ) async {
    WidgetsFlutterBinding.ensureInitialized();
    config.setDefaults(defaults);
    if (!count) analytics.setEnabled(false);
    final Map<String, Object?> device;
    try {
      device = await native.info();
    } catch (e) {
      // The web, a desktop or a unit test: the app runs on its defaults.
      if (e is! MissingPluginException) debugPrint('AppDeck is off: $e');
      analytics.setEnabled(false);
      config.settle();
      _identity.future.ignore();
      _identity.completeError(const AppDeckException.unavailable());
      return;
    }
    final clock = ServerClock(device: now);
    final identity = Identity(native: native, maker: maker, clock: clock)..onRegistered = analytics.registered;
    final dio = Dio(
      BaseOptions(
        baseUrl: server,
        connectTimeout: const Duration(seconds: 15),
        sendTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 20),
      ),
    );
    if (adapter != null) dio.httpClientAdapter = adapter;
    final api = AppDeckApi(dio: dio, identity: identity, device: device);
    final running = _running = _Running(api, native, refreshEvery);
    await _loadSaved(running);
    feedback.attach(api);
    _identity.complete(identity);
    await analytics.attach(native, clock, (package) => api.send('POST', '/v1/events', package));
    running.watch(
      onOpen: () {
        analytics.opened();
        running.isDue ? unawaited(refresh()) : running.plan(refresh);
      },
      onLeave: analytics.left,
    );
    unawaited(refresh());
  }

  /// Asks the server for the newest config and status now. True when it answered. Never throws.
  static Future<bool> refresh() async {
    final running = _running;
    if (running == null) return false;
    return running.asking ??= _refresh(running).whenComplete(() => running.asking = null);
  }

  static Future<bool> _refresh(_Running running) async {
    try {
      final answer = await running.api.open();
      if (_running != running) return false;
      final at = running.api.identity.clock.now;
      final values = (answer['values'] as Map? ?? const {}).cast<String, Object?>();
      _status.value = AppDeckStatus(
        updateRequired: answer['update_required'] == true,
        minVersion: answer['min_version'] as String?,
        maintenance: answer['maintenance'] as String?,
      );
      running.done(refresh, maintenance: _status.value.inMaintenance);
      config.take(values, at: at, fresh: true);
      config.settle();
      unawaited(
        running.native
            .write(
              _file,
              jsonEncode({
                ...answer,
                'at': at.millisecondsSinceEpoch,
                'version': running.api.device['version'],
                'app': running.api.identity.maker.kid,
              }),
            )
            .catchError((_) {}),
      );
      return true;
    } catch (e) {
      if (_running != running) return false;
      if (e is AppDeckException && e.isRefusal) _status.value = AppDeckStatus(refusal: e);
      if (e is! AppDeckException || !e.isOffline) debugPrint('AppDeck: $e');
      config.settle();
      running.tryLater(refresh);
      return false;
    }
  }

  static Future<void> _loadSaved(_Running running) async {
    try {
      final saved = (jsonDecode(await running.native.read(_file) ?? '{}') as Map).cast<String, Object?>();
      if (saved['app'] != running.api.identity.maker.kid) return;
      config.take(
        (saved['values'] as Map? ?? const {}).cast<String, Object?>(),
        at: DateTime.fromMillisecondsSinceEpoch((saved['at']! as num).toInt()),
        fresh: false,
      );
      // A needed update stays needed offline, until the app really is updated. Maintenance may be over by now.
      if (saved['update_required'] == true && saved['version'] == running.api.device['version']) {
        _status.value = AppDeckStatus(updateRequired: true, minVersion: saved['min_version'] as String?);
      }
    } catch (_) {
      // A damaged file is replaced by the next answer.
    }
  }

  /// Adds a fresh token to every request [dio] sends to [hosts], and to no other address.
  /// Without [hosts] that is AppDeck's own server. Call it after adding your other interceptors.
  static void protect(Dio dio, {Set<String>? hosts}) {
    dio.interceptors.add(
      TokenInterceptor(
        dio: dio,
        hosts: () => hosts ?? {_host},
        identity: () => _identity.future,
        onStatus: () => unawaited(refresh()),
      ),
    );
  }

  /// The header for one request sent without Dio. Make it right before sending: it works once, for two minutes,
  /// and only for exactly this method, address and [body].
  static Future<Map<String, String>> headersFor(String method, Uri url, {String? body, List<int>? bodyBytes}) async {
    final identity = await _identity.future;
    final path = url.path.isEmpty ? '/' : url.path;
    return {TokenInterceptor.header: await identity.token(method, path, bodyBytes ?? utf8.encode(body ?? ''))};
  }

  /// Lets a test start again from nothing.
  @visibleForTesting
  static void reset() {
    _running?.stop();
    _running = null;
    _starting = null;
    _identity = Completer();
    _status.value = const AppDeckStatus();
    config.clear();
    analytics.clear();
    feedback.attach(null);
  }
}

/// What exists only while AppDeck runs.
class _Running {
  _Running(this.api, this.native, this.refreshEvery);

  static const _waits = [Duration(seconds: 10), Duration(seconds: 45), Duration(minutes: 3), Duration(minutes: 10)];

  final AppDeckApi api;
  final AppDeckNative native;
  final Duration refreshEvery;
  Future<bool>? asking;
  DateTime? _answered;
  Timer? _later;
  AppLifecycleListener? _life;
  var _tries = 0;
  var _visible = true;

  Identity get identity => api.identity;

  /// During maintenance the app asks every minute, so it opens again soon after the panel ends it.
  static const _maintenance = Duration(minutes: 1);
  var _inMaintenance = false;

  bool get isDue => _answered == null || _inMaintenance || DateTime.now().difference(_answered!).abs() >= refreshEvery;

  void done(Future<bool> Function() again, {required bool maintenance}) {
    _answered = DateTime.now();
    _inMaintenance = maintenance;
    _tries = 0;
    plan(again);
  }

  /// The next question while the app stays open.
  void plan(Future<bool> Function() again) {
    _later?.cancel();
    if (_visible) _later = Timer(_inMaintenance ? _maintenance : refreshEvery, again);
  }

  void tryLater(Future<bool> Function() again) {
    _later?.cancel();
    if (!_visible) return;
    _later = Timer(_waits[_tries < _waits.length ? _tries++ : _waits.length - 1], again);
  }

  void watch({required VoidCallback onOpen, required VoidCallback onLeave}) {
    _life = AppLifecycleListener(
      onShow: () {
        _visible = true;
        onOpen();
      },
      onHide: () {
        _visible = false;
        _later?.cancel();
        onLeave();
      },
    );
  }

  void stop() {
    _later?.cancel();
    _life?.dispose();
  }
}
