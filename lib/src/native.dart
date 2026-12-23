import 'package:flutter/services.dart';

/// What only the phone itself can do. Tests replace it.
abstract interface class AppDeckNative {
  Future<Map<String, Object?>> info();

  /// The public half of this installation's key, made on first use.
  Future<({Uint8List x, Uint8List y, bool hardware})> key({bool reset = false, bool software = false});

  /// An ECDSA P-256 signature over the SHA-256 of [data], in DER form.
  Future<Uint8List> sign(Uint8List data);

  Future<String?> read(String name);

  /// Null deletes the file.
  Future<void> write(String name, String? text);
}

class ChannelNative implements AppDeckNative {
  const ChannelNative();

  static const _channel = MethodChannel('appdeck_sdk');

  @override
  Future<Map<String, Object?>> info() async => (await _channel.invokeMapMethod<String, Object?>('info'))!;

  @override
  Future<({Uint8List x, Uint8List y, bool hardware})> key({bool reset = false, bool software = false}) async {
    final k = (await _channel.invokeMapMethod<String, Object?>('key', {'reset': reset, 'software': software}))!;
    return (x: k['x']! as Uint8List, y: k['y']! as Uint8List, hardware: k['hardware']! as bool);
  }

  @override
  Future<Uint8List> sign(Uint8List data) async => (await _channel.invokeMethod<Uint8List>('sign', {'data': data}))!;

  @override
  Future<String?> read(String name) => _channel.invokeMethod<String>('read', {'name': name});

  @override
  Future<void> write(String name, String? text) =>
      _channel.invokeMethod<Object?>('write', {'name': name, 'text': text});
}
