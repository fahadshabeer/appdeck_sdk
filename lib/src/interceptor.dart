import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'api.dart';
import 'exception.dart';
import 'identity.dart';

/// Adds a token to requests for the app's own servers, and only to those.
class TokenInterceptor extends Interceptor {
  TokenInterceptor({required this.dio, required this.hosts, required this.identity, required this.onStatus});

  static const header = 'X-App-Token';
  static const _again = 'appdeck_again';

  final Dio dio;
  final Set<String> Function() hosts;
  final Future<Identity> Function() identity;

  /// Called when an answer says that maintenance began or the app was switched off.
  final void Function() onStatus;

  bool _ours(RequestOptions o) => hosts().contains(o.uri.host);

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    if (!_ours(options)) return handler.next(options);
    try {
      final body = await _settle(options);
      final path = options.uri.path;
      options.headers[header] = await (await identity()).token(options.method, path.isEmpty ? '/' : path, body);
      handler.next(options);
    } on AppDeckException catch (e) {
      _refuse(options, handler, e);
    } catch (e) {
      handler.reject(DioException(requestOptions: options, error: e, message: '$e'));
    }
  }

  /// Turns the body into its final form, because the token carries a fingerprint of exactly what is sent.
  Future<List<int>> _settle(RequestOptions o) async {
    final data = o.data;
    switch (data) {
      case null:
        return const [];
      case final Uint8List bytes:
        return bytes;
      case final String text:
        return utf8.encode(text);
      case final FormData form:
        o.contentType = '${Headers.multipartFormDataContentType}; boundary=${form.boundary}';
        final bytes = await form.readAsBytes();
        o.headers[Headers.contentLengthHeader] = bytes.length;
        o.data = bytes;
        return bytes;
      case Stream():
        throw UnsupportedError('A stream can\'t be signed. Send bytes, or remove this host from AppDeck.protect.');
      default:
        o.contentType ??= Headers.jsonContentType;
        final text = await dio.transformer.transformRequest(o);
        o.data = text;
        return utf8.encode(text);
    }
  }

  /// A refusal looks like the server's own answer; a missing connection looks like any other missing connection.
  void _refuse(RequestOptions o, RequestInterceptorHandler handler, AppDeckException e) {
    final status = e.statusCode;
    if (status == null) {
      return handler.reject(
        DioException(requestOptions: o, type: DioExceptionType.connectionError, error: e, message: e.message),
      );
    }
    final answer = Response<Object?>(
      requestOptions: o,
      statusCode: status,
      data: {'error': true, 'key': e.key, 'message': e.message},
    );
    if (o.validateStatus(status)) return handler.resolve(answer);
    handler.reject(
      DioException.badResponse(statusCode: status, requestOptions: o, response: answer).copyWith(error: e),
    );
  }

  /// Sends once more after fixing the clock or registering again.
  Future<Response<Object?>?> _repaired(Response<Object?>? r) async {
    final o = r?.requestOptions;
    final said = r?.data;
    if (o != null && _ours(o) && (r!.statusCode ?? 0) >= 400 && said is Map) {
      if (AppDeckException.statusKeys.contains(said['key'])) onStatus();
    }
    if (r == null || o == null || !_ours(o) || o.extra[_again] == true || !const {401, 403}.contains(r.statusCode)) {
      return null;
    }
    final data = r.data;
    if (data is! Map || !await repair(data.cast<String, Object?>(), await identity())) return null;
    return dio.fetch<Object?>(o..extra[_again] = true);
  }

  @override
  Future<void> onResponse(Response<Object?> response, ResponseInterceptorHandler handler) async {
    try {
      handler.next(await _repaired(response) ?? response);
    } on DioException catch (e) {
      handler.reject(e);
    }
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    try {
      final better = await _repaired(err.response);
      better == null ? handler.next(err) : handler.resolve(better);
    } on DioException catch (e) {
      handler.next(e);
    }
  }
}
