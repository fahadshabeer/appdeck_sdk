import 'dart:async';
import 'dart:convert';

import 'exception.dart';
import 'native.dart';
import 'server_clock.dart';
import 'token_maker.dart';

/// Counts what people do in the app. Events wait on the phone and leave in packages, so nothing is lost offline
/// and the network is rarely used. The panel shows them under the app's Analytics section.
class AppDeckAnalytics {
  static const _file = 'events';
  static const _package = 100;
  static const _most = 1000;
  static const _sendAt = 25;
  static const _every = Duration(seconds: 30);
  static const _newSession = Duration(minutes: 30);

  AppDeckNative? _native;
  ServerClock _clock = ServerClock();
  Future<void> Function(Map<String, Object?> package)? _send;

  var _on = true;
  var _waiting = <Map<String, Object?>>[];
  Map<String, Object?>? _leaving;
  var _props = <String, String>{};
  var _newProps = <String, String>{};
  Timer? _timer;
  Future<void>? _busy;
  var _fails = 0;
  var _tellAll = false;
  String? _screen;
  DateTime? _openedAt;
  DateTime? _leftAt;

  bool get isEnabled => _on;

  /// Events still on the phone.
  int get waiting => _waiting.length + ((_leaving?['events'] as List?)?.length ?? 0);

  /// Switch off when a user says no to statistics. What still waits is deleted.
  void setEnabled(bool on) {
    _on = on;
    if (on) return;
    _waiting = [];
    _leaving = null;
    _newProps = {};
    unawaited(_save());
  }

  /// Counts an event. [params] may hold text, numbers and true/false. Don't put links, names or emails in them.
  void log(String name, [Map<String, Object?> params = const {}]) {
    final id = eventName(name);
    if (!_on || id.isEmpty) return;
    _waiting.add({
      'name': id,
      'at': _clock.now.millisecondsSinceEpoch,
      if (params.isNotEmpty) 'params': {for (final p in params.entries.take(25)) eventName(p.key): ?_plain(p.value)},
    });
    if (_waiting.length > _most) _waiting.removeRange(0, _waiting.length - _most);
    if (_waiting.length >= _sendAt && _fails == 0) unawaited(send());
    _wake();
  }

  /// Counts a screen. The same screen twice in a row counts once.
  void screen(String name) {
    final id = eventName(name);
    if (id.isEmpty || id == _screen) return;
    _screen = id;
    log('screen_view', {'screen': id});
  }

  /// Something true about this user, such as their plan or language. Sent only when it changes.
  void setUserProperty(String name, Object value) {
    final id = eventName(name);
    final text = '${_plain(value) ?? ''}';
    if (!_on || id.isEmpty || text.isEmpty || (_newProps[id] ?? _props[id]) == text) return;
    _newProps[id] = text;
    _wake();
  }

  /// Sends what waits now. Never throws; what couldn't leave stays for later.
  Future<void> send() => _busy ??= _sendAll().whenComplete(() => _busy = null);

  Future<void> _sendAll() async {
    final send = _send;
    if (send == null) return;
    while (_on && _send == send && _hasNews) {
      var package = _leaving;
      if (package == null) {
        final events = _waiting.take(_package).toList();
        _waiting = _waiting.skip(events.length).toList();
        // The id stays the same on every try, so the server counts a package once.
        package = _leaving = {'batch': randomId(), 'events': events, 'props': _newProps};
        _newProps = {};
        await _save();
      }
      try {
        await send(package);
      } on AppDeckException catch (e) {
        final broken = e.statusCode == 400 || e.statusCode == 413 || e.statusCode == 422;
        if (!broken) {
          _fails++;
          break;
        }
      }
      // Switched off or started anew meanwhile: what was cleared stays cleared.
      if (!identical(_leaving, package)) return;
      _fails = 0;
      _leaving = null;
      _props = {..._props, ...(package['props']! as Map).cast<String, String>()};
      await _save();
    }
  }

  bool get _hasNews => _leaving != null || _waiting.isNotEmpty || _newProps.isNotEmpty;

  /// What was sent before goes out again. A package on its way arrives after the registration, so it isn't repeated.
  void _forgetSent() {
    _newProps = {..._props, ..._newProps};
    _props = {};
  }

  void _wake() {
    if (_send == null || _timer != null) return;
    // Without a connection it asks less and less often, at most every 16 minutes.
    _timer = Timer(_every * (1 << _fails.clamp(0, 5)), () async {
      _timer = null;
      await send();
      if (waiting > 0) _wake();
    });
  }

  void _start() {
    final left = _leftAt;
    _openedAt = _clock.now;
    if (left != null && _openedAt!.difference(left) < _newSession) return;
    _screen = left == null ? _screen : null;
    log('session_start');
  }

  void _leave() {
    final opened = _openedAt;
    if (opened == null) return;
    _leftAt = _clock.now;
    _openedAt = null;
    final seconds = _leftAt!.difference(opened).inSeconds;
    if (seconds > 0 && seconds < 86400) log('app_use', {'seconds': seconds});
    unawaited(_save().then((_) => send()));
  }

  Future<void> _load() async {
    try {
      final saved = jsonDecode(await _native?.read(_file) ?? '{}') as Map;
      _waiting = [
        ...((saved['waiting'] as List?) ?? const []).map((e) => (e as Map).cast<String, Object?>()),
        ..._waiting,
      ];
      _leaving = (saved['leaving'] as Map?)?.cast<String, Object?>();
      _props = ((saved['props'] as Map?) ?? const {}).cast<String, String>();
      _newProps = {...((saved['new_props'] as Map?) ?? const {}).cast<String, String>(), ..._newProps}
        ..removeWhere((k, v) => _props[k] == v);
    } catch (_) {
      // A damaged file is replaced by the next save.
    }
  }

  Future<void> _save() async {
    try {
      await _native?.write(
        _file,
        jsonEncode({'waiting': _waiting, 'leaving': _leaving, 'props': _props, 'new_props': _newProps}),
      );
    } catch (_) {
      // Statistics must never disturb the app.
    }
  }

  static Object? _plain(Object? v) => switch (v) {
    final num n when n.isFinite => n,
    final bool b => b,
    final Enum e => e.name,
    final String s when s.trim().isNotEmpty => s.trim().length > 100 ? s.trim().substring(0, 100) : s.trim(),
    _ => null,
  };

  /// `Download Done` and `downloadDone` both become `download_done`: small letters, up to 40.
  static String eventName(String raw) {
    final name = raw
        .replaceAllMapped(RegExp('([a-z0-9])([A-Z])'), (m) => '${m[1]}_${m[2]}')
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^[_0-9]+|_+$'), '');
    return name.length > 40 ? name.substring(0, 40) : name;
  }
}

/// Only for the SDK itself.
extension AnalyticsInternals on AppDeckAnalytics {
  Future<void> attach(AppDeckNative native, ServerClock clock, Future<void> Function(Map<String, Object?>) send) async {
    _native = native;
    _clock = clock;
    if (_on) {
      await _load();
      if (_tellAll) _forgetSent();
      _tellAll = false;
    } else {
      await _save();
    }
    _send = send;
    opened();
    _wake();
  }

  /// A new record on the server gets all user properties again.
  void registered() {
    // Before the saved state is read there is nothing to repeat yet.
    if (_send == null) {
      _tellAll = true;
      return;
    }
    _forgetSent();
    if (_newProps.isNotEmpty) _wake();
  }

  void opened() => _start();

  void left() => _leave();

  void clear() {
    _timer?.cancel();
    _timer = null;
    _native = null;
    _send = null;
    _on = true;
    _waiting = [];
    _leaving = null;
    _props = {};
    _newProps = {};
    _fails = 0;
    _tellAll = false;
    _screen = null;
    _openedAt = null;
    _leftAt = null;
  }
}
