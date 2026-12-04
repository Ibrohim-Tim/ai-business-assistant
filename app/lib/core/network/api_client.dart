import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOException;

import 'package:http/http.dart' as http;

import 'api_error.dart';

/// Единственный маршрут без `Authorization`: обмен кода активации на токен.
const String activatePath = '/v1/auth/activate';

/// Значения `error` в теле `403` и `503`, которыми сервер закрывает отчёты и ассистента (ТЗ, «Биллинг»).
const String subscriptionInactiveError = 'subscription_inactive';
const String subscriptionUnavailableError = 'subscription_unavailable';

typedef TokenReader = String? Function();

/// HTTP-клиент приложения.
///
/// - `Authorization: Bearer` на всех путях, кроме [activatePath];
/// - код активации передаётся только в теле `POST` (параметров запроса у `POST` нет);
/// - перенаправления не выполняются, `3xx` — ошибка; свой `HttpClient` и проверка сертификата не подменяются;
/// - таймаут: [defaultActivationTimeout] для активации, [defaultRequestTimeout] для остальных;
/// - `401` на защищённом маршруте один раз вызывает [onUnauthorized] для данного токена, даже при
///   параллельных запросах, и только если токен ещё текущий (запоздавший ответ на старый токен
///   новую сессию не сбрасывает);
/// - `403 subscription_inactive` и `503 subscription_unavailable` на защищённом маршруте один раз на ответ вызывают
///   [onSubscriptionInactive] и [onSubscriptionUnavailable] (тоже только для текущего токена; повторы гасит `AuthCubit`);
///   любые другие `403` и `503` остаются обычными отказами;
/// - ошибки типизированы ([ApiException]) и не содержат текстов ответов; ничего не логируется.
class ApiClient {
  ApiClient({
    required this.baseUrl,
    required http.Client httpClient,
    required this._readToken,
    required this._onUnauthorized,
    this._onSubscriptionInactive,
    this._onSubscriptionUnavailable,
    this.activationTimeout = defaultActivationTimeout,
    this.requestTimeout = defaultRequestTimeout,
  }) : _http = httpClient;

  static const Duration defaultActivationTimeout = Duration(seconds: 10);
  static const Duration defaultRequestTimeout = Duration(seconds: 20);

  final Uri baseUrl;
  final Duration activationTimeout;
  final Duration requestTimeout;

  final http.Client _http;
  final TokenReader _readToken;
  final void Function() _onUnauthorized;
  final void Function()? _onSubscriptionInactive;
  final void Function()? _onSubscriptionUnavailable;

  String? _invalidatedToken;

  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? query,
  }) => _send('GET', path, query: query);

  /// [bearer] — токен для этого одного запроса вместо текущего (отзыв токена, которого в памяти сессии уже нет); `401` на него
  /// [onUnauthorized] не вызывает: токен не текущий.
  Future<Map<String, dynamic>> postJson(
    String path, {
    Map<String, Object?>? body,
    String? bearer,
  }) => _send('POST', path, body: body, bearer: bearer);

  Future<Map<String, dynamic>> putJson(
    String path, {
    Map<String, Object?>? body,
  }) => _send('PUT', path, body: body);

  Future<Map<String, dynamic>> deleteJson(
    String path, {
    Map<String, String>? query,
  }) => _send('DELETE', path, query: query);

  Future<Map<String, dynamic>> patchJson(
    String path, {
    Map<String, Object?>? body,
  }) => _send('PATCH', path, body: body);

  void close() => _http.close();

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
    String? bearer,
  }) async {
    if (!path.startsWith('/')) {
      throw ArgumentError.value(path, 'path', 'должен начинаться с /');
    }
    final isActivation = path == activatePath;

    String? token;
    if (!isActivation) {
      token = bearer ?? _readToken();
      if (token == null || token.isEmpty) {
        throw const ApiUnauthorized();
      }
    }

    final request =
        http.Request(
            method,
            baseUrl.replace(
              path: path,
              queryParameters: (query == null || query.isEmpty) ? null : query,
            ),
          )
          ..followRedirects = false
          ..headers['accept'] = 'application/json';
    if (token != null) {
      request.headers['authorization'] = 'Bearer $token';
    }
    if (body != null) {
      request.headers['content-type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(body);
    }

    final http.Response response;
    try {
      response = await (() async {
        final streamed = await _http.send(request);
        return http.Response.fromStream(streamed);
      })().timeout(isActivation ? activationTimeout : requestTimeout);
    } on TimeoutException {
      throw const ApiTimeout();
    } on http.ClientException {
      throw const ApiNetworkError();
    } on IOException {
      throw const ApiNetworkError();
    }

    final status = response.statusCode;
    if (status >= 200 && status < 300) return _decode(response);
    if (status >= 300 && status < 400) throw ApiRedirect(status);
    if (status == 401) {
      if (token != null) _notifyUnauthorized(token);
      throw const ApiUnauthorized();
    }
    if (status == 403 && _errorCode(response) == subscriptionInactiveError) {
      if (token != null && _readToken() == token) {
        _onSubscriptionInactive?.call();
      }
      throw const ApiSubscriptionInactive();
    }
    if (status == 503 && _errorCode(response) == subscriptionUnavailableError) {
      if (token != null && _readToken() == token) {
        _onSubscriptionUnavailable?.call();
      }
      throw const ApiSubscriptionUnavailable();
    }
    if (status == 429) {
      throw ApiRateLimited(retryAfterSeconds: _retryAfter(response));
    }
    if (status >= 400 && status < 500) throw ApiRejected(status);
    if (status >= 500) throw ApiServerError(status);
    throw const ApiBadResponse();
  }

  /// `Retry-After` в секундах: только целое положительное число; HTTP-дата, ноль, отрицательное и мусор дают `null`.
  int? _retryAfter(http.Response response) {
    String? raw;
    for (final entry in response.headers.entries) {
      if (entry.key.toLowerCase() == 'retry-after') raw = entry.value;
    }
    final seconds = int.tryParse((raw ?? '').trim());
    return seconds != null && seconds > 0 ? seconds : null;
  }

  /// Поле `error` тела ответа; `null`, если тело не JSON-объект или поля нет. Больше ничего из тела не читается.
  String? _errorCode(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        final code = decoded['error'];
        if (code is String) return code;
      }
    } on FormatException {
      // не JSON: обычный отказ
    }
    return null;
  }

  void _notifyUnauthorized(String usedToken) {
    if (_readToken() != usedToken) return;
    if (_invalidatedToken == usedToken) return;
    _invalidatedToken = usedToken;
    _onUnauthorized();
  }

  Map<String, dynamic> _decode(http.Response response) {
    if (response.bodyBytes.isEmpty) return const <String, dynamic>{};
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // тело не JSON: ниже общая ошибка без текста
    }
    throw const ApiBadResponse();
  }
}
