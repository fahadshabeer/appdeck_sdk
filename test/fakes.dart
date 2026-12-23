import 'dart:convert';

import 'package:appdeck_sdk/src/native.dart';
import 'package:appdeck_sdk/src/token_maker.dart';
import 'package:cryptography/cryptography.dart' as c;
import 'package:cryptography/dart.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:pointycastle/export.dart';

Uint8List _fixed(BigInt n) =>
    Uint8List.fromList([for (var i = 31; i >= 0; i--) ((n >> (8 * i)) & BigInt.from(255)).toInt()]);
BigInt _number(List<int> b) => b.fold(BigInt.zero, (n, x) => (n << 8) | BigInt.from(x));
final _curve = ECDomainParameters('prime256v1');
SecureRandom _random() => FortunaRandom()
  ..seed(
    KeyParameter(
      Uint8List.fromList(List.generate(32, (i) => (DateTime.now().microsecondsSinceEpoch >> (i % 7)) & 255)),
    ),
  );

/// A pretend phone with a real key.
class FakePhone implements AppDeckNative {
  final files = <String, String>{};
  Map<String, Object?> device = {
    'os': 'android',
    'os_version': '15',
    'device': 'Pixel 9',
    'brand': 'Google',
    'version': '1.0.0',
    'country': 'PK',
    'language': 'ur',
  };
  AsymmetricKeyPair<ECPublicKey, ECPrivateKey>? _pair;
  var keysMade = 0;
  var software = false;

  /// The Keystore stops working, as it does on some phones.
  var broken = false;

  @override
  Future<Map<String, Object?>> info() async => device;

  @override
  Future<({Uint8List x, Uint8List y, bool hardware})> key({bool reset = false, bool software = false}) async {
    if (reset) _pair = null;
    if (software) this.software = true;
    if (_pair == null) {
      keysMade++;
      final g = ECKeyGenerator()..init(ParametersWithRandom(ECKeyGeneratorParameters(_curve), _random()));
      final p = g.generateKeyPair();
      _pair = AsymmetricKeyPair(p.publicKey, p.privateKey);
    }
    final q = _pair!.publicKey.Q!;
    return (x: _fixed(q.x!.toBigInteger()!), y: _fixed(q.y!.toBigInteger()!), hardware: !this.software);
  }

  @override
  Future<Uint8List> sign(Uint8List data) async {
    if (broken && !software) throw PlatformException(code: 'appdeck', message: 'Keystore error');
    final s = Signer('SHA-256/ECDSA')
      ..init(true, ParametersWithRandom(PrivateKeyParameter<ECPrivateKey>(_pair!.privateKey), _random()));
    final sig = s.generateSignature(data) as ECSignature;
    List<int> part(BigInt n) {
      final b = _fixed(n).skipWhile((x) => x == 0).toList();
      if (b.first > 127) b.insert(0, 0);
      return [2, b.length, ...b];
    }

    final body = [...part(sig.r), ...part(sig.s)];
    return Uint8List.fromList([0x30, body.length, ...body]);
  }

  @override
  Future<String?> read(String name) async => files[name];

  @override
  Future<void> write(String name, String? text) async => text == null ? files.remove(name) : files[name] = text;
}

typedef Seen = ({String method, String path, String host, Map<String, dynamic>? body, String raw, String? token});

/// A pretend AppDeck server that really opens the box and checks the signature.
class FakeServer implements HttpClientAdapter {
  FakeServer._(this._pair, this.publicKey);

  static Future<FakeServer> start() async {
    final pair = await DartX25519().newKeyPair();
    final open = await pair.extractPublicKey();
    return FakeServer._(pair, 'pk_live_${_b64(open.bytes)}');
  }

  final c.SimpleKeyPair _pair;
  final String publicKey;
  final phones = <String, Map<String, dynamic>>{};
  final seen = <Seen>[];
  final _used = <String>{};
  DateTime Function() now = DateTime.now;
  var offline = false;
  var sendsDate = true;

  /// Answers by path; anything else gets `{ok: true}`.
  final answers = <String, (int, Map<String, Object?>) Function(Seen r)>{};
  Map<String, Object?> config = {
    'values': <String, Object?>{},
    'update_required': false,
    'min_version': null,
    'maintenance': null,
  };

  int count(String path) => seen.where((r) => r.path == path).length;
  Iterable<Seen> at(String path) => seen.where((r) => r.path == path);

  static String _b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
  static Uint8List _un(String s) => base64Url.decode(base64Url.normalize(s));
  static Map<String, dynamic> _json(String s) => jsonDecode(utf8.decode(_un(s))) as Map<String, dynamic>;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? stream, Future<void>? cancel) async {
    if (offline) throw DioException.connectionError(requestOptions: o, reason: 'offline');
    final bytes = stream == null ? <int>[] : await stream.expand((b) => b).toList();
    final raw = utf8.decode(bytes, allowMalformed: true);
    Map<String, dynamic>? body;
    try {
      body = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {}
    final r = (
      method: o.method,
      path: o.uri.path,
      host: o.uri.host,
      body: body,
      raw: raw,
      token: o.headers['X-App-Token'] as String?,
    );
    seen.add(r);
    final (status, answer) = r.token == null
        ? (401, <String, Object?>{'key': 'missing_api_key'})
        : await _check(r, bytes) ?? _answer(r);
    return ResponseBody.fromString(
      jsonEncode({if (status >= 400) 'error': true, ...answer}),
      status,
      headers: {
        'content-type': ['application/json'],
        if (sendsDate) 'date': [_httpDate(now().toUtc())],
      },
    );
  }

  (int, Map<String, Object?>) _answer(Seen r) {
    final own = answers[r.path];
    if (own != null) return own(r);
    if (r.path == '/v1/installs') return (200, {'install_id': phones.keys.last});
    if (r.path == '/v1/open') return (200, config);
    return (200, {'ok': true});
  }

  Future<(int, Map<String, Object?>)?> _check(Seen r, List<int> bytes) async {
    final [head, empty, iv, text, tag] = r.token!.split('.');
    final h = _json(head);
    if (empty != '' || h['kid'] != publicKey.substring(8, 24)) return (401, {'key': 'invalid_token'});
    final shared = await DartX25519().sharedSecretKey(
      keyPair: _pair,
      remotePublicKey: c.SimplePublicKey(_un((h['epk'] as Map)['x'] as String), type: c.KeyPairType.x25519),
    );
    final jwt = utf8.decode(
      await DartAesGcm.with256bits().decrypt(
        c.SecretBox(_un(text), nonce: _un(iv), mac: c.Mac(_un(tag))),
        secretKey: c.SecretKey(TokenMaker.boxKey(await shared.extractBytes())),
        aad: ascii.encode(head),
      ),
    );
    final [jh, jp, js] = jwt.split('.');
    final who = _json(jh);
    final note = _json(jp);
    final jwk = (who['jwk'] ?? phones[who['kid']]) as Map<String, dynamic>?;
    if (jwk == null) return (401, {'key': 'unknown_install'});
    final point = _curve.curve.createPoint(_number(_un(jwk['x'] as String)), _number(_un(jwk['y'] as String)));
    final s = _un(js);
    final good = (Signer('SHA-256/ECDSA')..init(false, PublicKeyParameter<ECPublicKey>(ECPublicKey(point, _curve))))
        .verifySignature(ascii.encode('$jh.$jp'), ECSignature(_number(s.sublist(0, 32)), _number(s.sublist(32))));
    if (!good) return (401, {'key': 'invalid_token'});
    final time = now().millisecondsSinceEpoch ~/ 1000;
    if ((time - (note['iat'] as int)).abs() > 100) return (401, {'key': 'token_expired', 'server_time': time});
    if (note['req'] != '${r.method} ${r.path}' || note['body'] != _b64(const DartSha256().hashSync(bytes).bytes))
      return (401, {'key': 'request_changed'});
    if (!_used.add(note['jti'] as String)) return (401, {'key': 'token_used'});
    if (who['jwk'] != null) phones['ins_${(jwk['x'] as String).substring(0, 20)}'] = jwk;
    return null;
  }

  static String _httpDate(DateTime d) {
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    String two(int n) => '$n'.padLeft(2, '0');
    return 'Mon, ${two(d.day)} ${m[d.month - 1]} ${d.year} ${two(d.hour)}:${two(d.minute)}:${two(d.second)} GMT';
  }
}
