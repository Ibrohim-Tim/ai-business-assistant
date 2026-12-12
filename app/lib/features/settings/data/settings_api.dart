import 'package:equatable/equatable.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_error.dart';
import '../../auth/data/auth_api.dart' show ClientSettings;

/// Версия текста согласия на облако, которую показывает ЭТО приложение. Сервер принимает согласие только на свою действующую версию
/// (иначе `409`): если текст на сервере сменился, приложение просит обновиться, а не отправляет согласие на текст, которого не видело.
const String cloudConsentTextVersion = '2026-12-12-v2-draft';

/// Состояние согласия клиента на отправку данных в облако (`GET /v1/me/consents`).
class CloudConsent extends Equatable {
  const CloudConsent({required this.given, required this.requiredVersion});

  /// Согласие дано на действующую версию текста.
  final bool given;

  /// Версия текста, которую сейчас требует сервер.
  final String requiredVersion;

  /// Приложение показывает именно этот текст.
  bool get textMatchesApp => requiredVersion == cloudConsentTextVersion;

  static CloudConsent? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final given = json['given'];
    final required = json['required_version'];
    if (given is! bool || required is! String || required.isEmpty) return null;
    return CloudConsent(given: given, requiredVersion: required);
  }

  @override
  List<Object?> get props => [given, requiredVersion];
}

/// Согласие дано на старую версию текста: приложение его не показывало.
final class ConsentVersionMismatch implements Exception {
  const ConsentVersionMismatch();

  @override
  String toString() => 'ConsentVersionMismatch';
}

/// Настройки клиента на сервере: согласие на облако (срок оплаты по умолчанию добавляется вместе с экраном «Долги»).
class SettingsApi {
  SettingsApi(this._client);

  final ApiClient _client;

  Future<CloudConsent> loadCloudConsent() async {
    final json = await _client.getJson('/v1/me/consents');
    final consent = CloudConsent.fromJson(json['cloud_llm']);
    if (consent == null) throw const ApiBadResponse();
    return consent;
  }

  /// Даёт или отзывает согласие. Дача уходит с версией текста, который показало приложение; `409` — [ConsentVersionMismatch].
  Future<CloudConsent> setCloudConsent({required bool given}) async {
    try {
      final json = await _client.putJson(
        '/v1/me/consents/cloud_llm',
        body: {
          'given': given,
          if (given) 'text_version': cloudConsentTextVersion,
        },
      );
      final consent = CloudConsent.fromJson(json);
      if (consent == null) throw const ApiBadResponse();
      return consent;
    } on ApiRejected catch (e) {
      if (e.status == 409) throw const ConsentVersionMismatch();
      rethrow;
    }
  }

  /// Срок оплаты по умолчанию: одно или оба значения (`PATCH /v1/me/settings`); ответ — настройки клиента целиком.
  Future<ClientSettings> setPaymentTerms({
    int? suppliersDays,
    int? customersDays,
  }) async {
    final json = await _client.patchJson(
      '/v1/me/settings',
      body: {
        'payment_term_suppliers_days': ?suppliersDays,
        'payment_term_customers_days': ?customersDays,
      },
    );
    return ClientSettings.fromJson(json);
  }
}
