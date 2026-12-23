import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

/// Makes one token for one request: a signed note inside a locked box, both in standard formats.
///
/// The note (JWT, ES256) names the request and is signed by this phone's own key. The box (JWE, ECDH-ES on X25519
/// with A256GCM) is locked with the app's public key, so only the server can open it.
class TokenMaker {
  TokenMaker(String publicKey) : _open = _read(publicKey) {
    _kid = publicKey.substring(_prefix.length, _prefix.length + 16);
  }

  static const _prefix = 'pk_live_';
  static final _random = Random.secure();
  static final _x25519 = DartX25519();
  static final _aes = DartAesGcm.with256bits();
  static final _sha = const DartSha256();

  final Uint8List _open;
  late final String _kid;

  /// The part of the public key the server finds the app by.
  String get kid => _kid;

  static Uint8List _read(String publicKey) {
    try {
      if (!publicKey.startsWith(_prefix)) throw const FormatException();
      final raw = base64Url.decode(base64Url.normalize(publicKey.substring(_prefix.length)));
      if (raw.length != 32) throw const FormatException();
      return raw;
    } on FormatException {
      throw ArgumentError('The AppDeck public key must start with pk_live_. Copy it from the app\'s "API keys" page.');
    }
  }

  /// [who] is `{'kid': installId}`, or `{'jwk': publicKey}` the first time.
  Future<String> make({
    required String method,
    required String path,
    required List<int> body,
    required Map<String, Object> who,
    required int seconds,
    required Future<Uint8List> Function(Uint8List data) sign,
  }) async {
    final note = {
      'req': '${method.toUpperCase()} $path',
      'body': _b64(_sha.hashSync(body).bytes),
      'iat': seconds,
      'jti': _b64(_bytes(16)),
    };
    final signed = '${_json({'alg': 'ES256', ...who})}.${_json(note)}';
    final signature = rawSignature(await sign(ascii.encode(signed)));
    return _lock('$signed.${_b64(signature)}');
  }

  Future<String> _lock(String text) async {
    final once = await _x25519.newKeyPair();
    final onceOpen = await once.extractPublicKey();
    final shared = await _x25519.sharedSecretKey(
      keyPair: once,
      remotePublicKey: SimplePublicKey(_open, type: KeyPairType.x25519),
    );
    final header = _json({
      'alg': 'ECDH-ES',
      'enc': 'A256GCM',
      'kid': _kid,
      'epk': {'kty': 'OKP', 'crv': 'X25519', 'x': _b64(onceOpen.bytes)},
    });
    final box = await _aes.encrypt(
      ascii.encode(text),
      secretKey: SecretKey(boxKey(await shared.extractBytes())),
      nonce: _bytes(12),
      aad: ascii.encode(header),
    );
    return '$header..${_b64(box.nonce)}.${_b64(box.cipherText)}.${_b64(box.mac.bytes)}';
  }

  /// Concat KDF of RFC 7518, 4.6.2, for `A256GCM` without party names.
  static List<int> boxKey(List<int> shared) {
    final name = ascii.encode('A256GCM');
    return _sha.hashSync([
      ..._u32(1),
      ...shared,
      ..._u32(name.length),
      ...name,
      ..._u32(0),
      ..._u32(0),
      ..._u32(256),
    ]).bytes;
  }

  /// Phones sign in DER form; tokens want the two numbers side by side, 32 bytes each.
  static Uint8List rawSignature(Uint8List der) {
    final out = Uint8List(64);
    var at = der[1] & 0x80 == 0 ? 2 : 2 + (der[1] & 0x7f);
    for (var part = 0; part < 2; part++) {
      if (der[at] != 0x02) throw const FormatException('Not a DER signature');
      final length = der[at + 1];
      final number = der.sublist(at + 2, at + 2 + length);
      final trimmed = number.length > 32 ? number.sublist(number.length - 32) : number;
      out.setRange((part + 1) * 32 - trimmed.length, (part + 1) * 32, trimmed);
      at += 2 + length;
    }
    return out;
  }

  static Uint8List _u32(int n) => (ByteData(4)..setUint32(0, n)).buffer.asUint8List();
  static Uint8List _bytes(int n) => Uint8List.fromList(List.generate(n, (_) => _random.nextInt(256)));
  static String _json(Map<String, Object> map) => _b64(utf8.encode(jsonEncode(map)));
  static String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
}

/// A short random name, used for sessions and packages of events.
String randomId() => TokenMaker._b64(TokenMaker._bytes(12));
