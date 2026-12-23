import 'dart:convert';

import 'package:dio/dio.dart';

import 'exception.dart';
import 'identity.dart';

/// AppDeck's own addresses. Every request carries a fresh token.
class AppDeckApi {
  AppDeckApi({required this.dio, required this.identity, required this.device}) {
    identity.register = _register;
  }

  final Dio dio;
  final Identity identity;

  /// Phone and app details, sent when registering and when opening the app.
  final Map<String, Object?> device;

  Future<String> _register() async {
    final answer = await _send(
      'POST',
      '/v1/installs',
      _some(['os', 'os_version', 'device', 'brand', 'country', 'language', 'version']),
      first: true,
    );
    return answer['install_id']! as String;
  }

  Future<Map<String, Object?>> open() =>
      send('POST', '/v1/open', _some(['version', 'os_version', 'country', 'language']));

  Future<Map<String, Object?>> send(String method, String path, [Object? data]) => _send(method, path, data);

  Map<String, Object?> _some(List<String> keys) => {for (final k in keys) k: device[k] ?? ''};

  Future<Map<String, Object?>> _send(
    String method,
    String path,
    Object? data, {
    bool first = false,
    bool again = false,
  }) async {
    final body = data == null ? '' : jsonEncode(data);
    final uri = Uri.parse(dio.options.baseUrl);
    final full = '${uri.path.replaceFirst(RegExp(r'/$'), '')}$path';
    final bytes = utf8.encode(body);
    final token = first ? await identity.firstToken(method, full, bytes) : await identity.token(method, full, bytes);
    final Response<Object?> r;
    try {
      r = await dio.request<Object?>(
        path,
        data: body.isEmpty ? null : body,
        options: Options(
          method: method,
          headers: {'X-App-Token': token},
          contentType: body.isEmpty ? null : Headers.jsonContentType,
          responseType: ResponseType.json,
          validateStatus: (_) => true,
        ),
      );
    } on DioException {
      throw const AppDeckException.offline();
    }
    identity.clock.learn(r.headers.value('date'));
    final answer = r.data is Map ? (r.data! as Map).cast<String, Object?>() : null;
    final status = r.statusCode ?? 0;
    if (status >= 200 && status < 300 && answer != null) return answer;
    if (!again && await repair(answer, identity, registering: first)) {
      return _send(method, path, data, first: first, again: true);
    }
    throw AppDeckException(
      answer?['key'] as String? ?? 'server_error',
      answer?['message'] as String? ?? 'Something went wrong. Please try again.',
      statusCode: status,
    );
  }
}

/// Fixes what a refused token points at. True means one more try is worth it.
Future<bool> repair(Map<String, Object?>? answer, Identity identity, {bool registering = false}) async {
  switch (answer?['key']) {
    case 'token_expired':
      final time = answer!['server_time'];
      if (time is num) identity.clock.set(DateTime.fromMillisecondsSinceEpoch((time * 1000).round()));
      return time is num;
    case 'unknown_install' when !registering:
      await identity.forget();
      return true;
    default:
      return false;
  }
}
