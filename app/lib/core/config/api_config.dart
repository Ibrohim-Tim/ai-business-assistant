import 'dart:io' show InternetAddress;

import 'package:flutter/foundation.dart';

/// Что не так с адресом сервера. Текст значения адреса в исключение не попадает.
enum ApiConfigProblem {
  /// В release-сборке не задан `API_BASE_URL`.
  missingInRelease,

  /// В profile-сборке не задан `API_BASE_URL`: на реальном устройстве 127.0.0.1 был бы самим устройством.
  missingInProfile,

  /// В release-сборке адрес не `https://`.
  notHttpsInRelease,

  /// Адрес не разобрался или содержит лишнее (путь, параметры, пользователя).
  invalid,

  /// В debug-сборке `http://` разрешён только для localhost, loopback и частных адресов.
  cleartextNotAllowed,
}

class ApiConfigException implements Exception {
  const ApiConfigException(this.problem);

  final ApiConfigProblem problem;

  @override
  String toString() => 'ApiConfigException(${problem.name})';
}

/// Адрес сервера. Задаётся при сборке: `--dart-define=API_BASE_URL=https://host[:port]`.
///
/// - release: адрес обязателен и только `https://`; иначе приложение не стартует (исключение при запуске);
/// - profile: адрес обязателен (profile собирают для реального устройства, где 127.0.0.1 — само устройство);
///   с адресом правила те же, что у debug; исключение App Transport Security для `http://` по локальной сети лежит в Info-Debug.plist,
///   его берут конфигурации Debug и Profile (profile нужен, чтобы смотреть плавность на телефоне), а release берёт Info.plist без него
///   (нужен `https://`);
/// - debug без адреса: `http://127.0.0.1:8080` (iOS-симулятор), на Android-эмуляторе `http://10.0.2.2:8080`;
/// - debug с адресом: `https://` любой, `http://` только для localhost, loopback и частных адресов
///   (10/8, 172.16/12, 192.168/16, fc00::/7), чтобы код и токен не уходили открытым текстом в интернет.
class ApiConfig {
  const ApiConfig._(this.baseUrl);

  /// Адрес без пути, параметров и пользователя: `схема://хост[:порт]`.
  final Uri baseUrl;

  static const String _definedBaseUrl = String.fromEnvironment('API_BASE_URL');

  factory ApiConfig.fromEnvironment() => ApiConfig.resolve(
    definedBaseUrl: _definedBaseUrl,
    isRelease: kReleaseMode,
    isProfile: kProfileMode,
    platform: defaultTargetPlatform,
  );

  static ApiConfig resolve({
    required String definedBaseUrl,
    required bool isRelease,
    bool isProfile = false,
    required TargetPlatform platform,
  }) {
    final raw = definedBaseUrl.trim();
    if (raw.isEmpty) {
      if (isRelease) {
        throw const ApiConfigException(ApiConfigProblem.missingInRelease);
      }
      if (isProfile) {
        throw const ApiConfigException(ApiConfigProblem.missingInProfile);
      }
      final host = platform == TargetPlatform.android
          ? '10.0.2.2'
          : '127.0.0.1';
      return ApiConfig._(Uri(scheme: 'http', host: host, port: 8080));
    }

    final uri = _parseOrigin(raw);
    if (isRelease) {
      if (uri.scheme != 'https') {
        throw const ApiConfigException(ApiConfigProblem.notHttpsInRelease);
      }
    } else if (uri.scheme == 'http' && !_isLocalHost(uri.host)) {
      throw const ApiConfigException(ApiConfigProblem.cleartextNotAllowed);
    }
    return ApiConfig._(uri);
  }

  static Uri _parseOrigin(String raw) {
    final uri = Uri.tryParse(raw);
    const invalid = ApiConfigException(ApiConfigProblem.invalid);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw invalid;
    }
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    );
  }

  static bool _isLocalHost(String host) {
    if (host.toLowerCase() == 'localhost') return true;
    final ip = InternetAddress.tryParse(host);
    if (ip == null) return false;
    if (ip.isLoopback) return true;
    final b = ip.rawAddress;
    if (b.length == 4) {
      return b[0] == 10 ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && b[1] == 168);
    }
    return b.length == 16 && (b[0] & 0xFE) == 0xFC;
  }
}
