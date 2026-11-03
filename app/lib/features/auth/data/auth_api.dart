import 'package:equatable/equatable.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_error.dart';

/// Ответ `POST /v1/auth/activate`. Токен показывается сервером один раз; в `toString` его нет.
class ActivatedSession {
  const ActivatedSession({
    required this.token,
    required this.clientId,
    required this.expiresAt,
  });

  final String token;
  final String clientId;
  final DateTime expiresAt;

  @override
  String toString() => 'ActivatedSession(clientId: $clientId)';
}

/// Ответ `GET /v1/me`.
class ClientProfile extends Equatable {
  const ClientProfile({required this.name, required this.industry});

  final String name;
  final String industry;

  @override
  List<Object?> get props => [name, industry];
}

/// Вызовы авторизации. Ошибки — [ApiException] из [ApiClient]; для `activate` `401` означает неверный код.
class AuthApi {
  AuthApi(this._client);

  final ApiClient _client;

  /// Обмен кода активации на токен. Код уходит только в теле запроса.
  Future<ActivatedSession> activate({
    required String code,
    String? deviceLabel,
  }) async {
    final json = await _client.postJson(
      activatePath,
      body: {
        'code': code,
        if (deviceLabel != null && deviceLabel.isNotEmpty)
          'device_label': deviceLabel,
      },
    );
    final token = json['token'];
    final clientId = json['client_id'];
    final expiresAt = json['expires_at'];
    if (token is! String ||
        token.isEmpty ||
        clientId is! String ||
        expiresAt is! String) {
      throw const ApiBadResponse();
    }
    final parsed = DateTime.tryParse(expiresAt);
    if (parsed == null) throw const ApiBadResponse();
    return ActivatedSession(
      token: token,
      clientId: clientId,
      expiresAt: parsed,
    );
  }

  /// Отзывает текущий токен на сервере (`204`).
  Future<void> logout() async {
    await _client.postJson('/v1/auth/logout');
  }

  Future<ClientProfile> me() async {
    final json = await _client.getJson('/v1/me');
    final name = json['name'];
    final industry = json['industry'];
    if (name is! String || name.isEmpty) throw const ApiBadResponse();
    return ClientProfile(
      name: name,
      industry: industry is String ? industry : '',
    );
  }
}
