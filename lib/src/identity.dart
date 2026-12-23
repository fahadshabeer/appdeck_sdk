import 'dart:convert';

import 'package:flutter/services.dart';

import 'exception.dart';
import 'native.dart';
import 'server_clock.dart';
import 'token_maker.dart';

/// Who this phone is to the server: its own key, and the id the server gave that key.
class Identity {
  Identity({required this.native, required this.maker, required this.clock});

  static const _file = 'install';

  final AppDeckNative native;
  final TokenMaker maker;
  final ServerClock clock;

  /// Registers this phone and answers with its id. Set by the API client.
  late Future<String> Function() register;

  /// Called when the server gave this phone a new record, which knows nothing about it yet.
  void Function()? onRegistered;

  String? _id;
  Future<String>? _finding;
  ({Uint8List x, Uint8List y, bool hardware})? _key;

  String? get installId => _id;

  /// True when the private key sits in the phone's secure chip or store.
  bool get isHardware => _key?.hardware ?? false;

  /// The saved id, or a new registration. Requests made at the same moment share one registration.
  Future<String> id() async {
    final known = _id;
    if (known != null) return known;
    return _finding ??= _find().whenComplete(() => _finding = null);
  }

  Future<String> _find() async {
    final saved = _readMap(await native.read(_file));
    // Without our own file this is a fresh install, even if the iPhone kept the old key.
    final key = _key ??= await native.key(reset: saved == null);
    if (saved?['x'] == base64Url.encode(key.x) && saved?['app'] == maker.kid && saved?['id'] is String) {
      return _id = saved!['id']! as String;
    }
    await native.write(_file, jsonEncode({'x': base64Url.encode(key.x)}));
    final id = await register();
    await native.write(_file, jsonEncode({'x': base64Url.encode(_key!.x), 'app': maker.kid, 'id': id}));
    _id = id;
    onRegistered?.call();
    return id;
  }

  /// The server doesn't know this phone any more, so it registers again with the same key.
  Future<void> forget() async {
    _id = null;
    final key = _key;
    await native.write(_file, key == null ? null : jsonEncode({'x': base64Url.encode(key.x)}));
  }

  Future<String> token(String method, String path, List<int> body) =>
      _safely(() async => _make(method, path, body, {'kid': await id()}));

  Future<String> firstToken(String method, String path, List<int> body) => _safely(() async {
    final key = _key!;
    return _make(method, path, body, {
      'jwk': {'kty': 'EC', 'crv': 'P-256', 'x': _b64(key.x), 'y': _b64(key.y)},
    });
  });

  Future<String> _make(String method, String path, List<int> body, Map<String, Object> who) =>
      maker.make(method: method, path: path, body: body, who: who, seconds: clock.seconds, sign: native.sign);

  /// A few phones lose or break their secure key. They continue with a new one, kept in the app's private folder.
  Future<String> _safely(Future<String> Function() make) async {
    try {
      return await make();
    } on PlatformException {
      try {
        _key = await native.key(reset: true, software: true);
        _id = null;
        await forget();
        return await make();
      } on PlatformException {
        throw const AppDeckException(
          'no_key',
          'This phone couldn\'t make a safe key. Restart the phone and try again.',
        );
      }
    } on MissingPluginException {
      throw const AppDeckException.unavailable();
    }
  }

  static String _b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');

  static Map<String, Object?>? _readMap(String? text) {
    try {
      return text == null ? null : (jsonDecode(text) as Map).cast<String, Object?>();
    } catch (_) {
      return null;
    }
  }
}
