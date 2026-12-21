import 'package:equatable/equatable.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_error.dart';
import '../../subscription/data/subscription_models.dart';
import '../domain/welcome.dart';

/// Ответ `POST /v1/auth/activate`. Токен показывается сервером один раз; в `toString` его нет, как и имени.
class ActivatedSession {
  const ActivatedSession({
    required this.token,
    required this.clientId,
    required this.expiresAt,
    this.firstName,
  });

  final String token;
  final String clientId;
  final DateTime expiresAt;

  /// Имя для приветствия из кода активации (`first_name`, необязательное): уже без пробелов по краям и не длиннее
  /// [maxFirstNameRunes] рун, пусто (`null`), если сервер его не прислал или прислал неподходящее значение (`parseFirstName`).
  final String? firstName;

  @override
  String toString() => 'ActivatedSession(clientId: $clientId)';
}

/// Срок оплаты по умолчанию в днях (настройка клиента, общая для его устройств): отдельно для поставщиков и для покупателей.
/// Без поля или с неподходящим значением (старый сервер, мусор) действует 14 и 14.
class ClientSettings extends Equatable {
  const ClientSettings({
    this.paymentTermSuppliersDays = defaultPaymentTermDays,
    this.paymentTermCustomersDays = defaultPaymentTermDays,
  });

  static const int defaultPaymentTermDays = 14;
  static const int maxPaymentTermDays = 365;

  final int paymentTermSuppliersDays;
  final int paymentTermCustomersDays;

  factory ClientSettings.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return const ClientSettings();
    int days(Object? v) => v is int && v >= 0 && v <= maxPaymentTermDays
        ? v
        : defaultPaymentTermDays;
    return ClientSettings(
      paymentTermSuppliersDays: days(json['payment_term_suppliers_days']),
      paymentTermCustomersDays: days(json['payment_term_customers_days']),
    );
  }

  @override
  List<Object?> get props => [
    paymentTermSuppliersDays,
    paymentTermCustomersDays,
  ];
}

/// Профиль бизнеса клиента из `client_profile` в `GET /v1/me`: вид бизнеса, налоговый режим, плательщик НДС, метод учёта. Его задаёт наша
/// сторона, приложение только читает. Значения остаются строками как пришли (пустая строка: не задано; [vatPayer] null: неизвестно), поэтому
/// новое значение на сервере приложение не ломает. Видимость блоков решает сервер (нет `tax_profile` в ответе: «Налоги» нет; у вида без
/// магазинов справочник пуст и плашка не рисуется), приложение их по этим полям само не прячет.
class ClientBusinessProfile extends Equatable {
  const ClientBusinessProfile({
    this.businessKind = '',
    this.taxRegime = '',
    this.vatPayer,
    this.accountingMethod = '',
  });

  final String businessKind;
  final String taxRegime;
  final bool? vatPayer;
  final String accountingMethod;

  /// Разбор объекта `client_profile`; не объект (нет, null, строка) даёт null.
  static ClientBusinessProfile? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    String text(Object? v) => v is String ? v : '';
    final vat = json['vat_payer'];
    return ClientBusinessProfile(
      businessKind: text(json['business_kind']),
      taxRegime: text(json['tax_regime']),
      vatPayer: vat is bool ? vat : null,
      accountingMethod: text(json['accounting_method']),
    );
  }

  @override
  List<Object?> get props => [
    businessKind,
    taxRegime,
    vatPayer,
    accountingMethod,
  ];
}

/// Ответ `GET /v1/me`: название и сфера клиента, подписка и реквизиты оплаты. Подписки и реквизитов в ответе может не
/// быть (старый сервер, поле не задано): тогда [subscription] пуст, [payment] пустой набор, и ничего не блокируется.
class ClientProfile extends Equatable {
  const ClientProfile({
    required this.name,
    required this.industry,
    this.subscription,
    this.payment = PaymentInfo.empty,
    this.settings = const ClientSettings(),
    this.hasTaxProfile = false,
    this.business,
  });

  final String name;
  final String industry;
  final SubscriptionInfo? subscription;
  final PaymentInfo payment;
  final ClientSettings settings;

  /// У клиента есть налоговый профиль (`tax_profile` в `GET /v1/me`): только тогда в «Ещё» есть «Налоги».
  final bool hasTaxProfile;

  /// Профиль бизнеса клиента (`client_profile`); null: сервер его не отдал (профиль не задан или старый сервер).
  final ClientBusinessProfile? business;

  /// Подписка не действует: показывается «Оплата истекла» вместо основного приложения.
  bool get accessClosed => subscription?.status.closesAccess ?? false;

  /// Тот же клиент с новыми настройками.
  ClientProfile withSettings(ClientSettings next) => ClientProfile(
    name: name,
    industry: industry,
    subscription: subscription,
    payment: payment,
    settings: next,
    hasTaxProfile: hasTaxProfile,
    business: business,
  );

  /// Тот же клиент с подпиской в статусе [status] (дата сохраняется): так профиль отражает `403 subscription_inactive`.
  ClientProfile withSubscriptionStatus(SubscriptionStatus status) =>
      ClientProfile(
        name: name,
        industry: industry,
        subscription:
            subscription?.withStatus(status) ??
            SubscriptionInfo(status: status),
        payment: payment,
        settings: settings,
        hasTaxProfile: hasTaxProfile,
        business: business,
      );

  @override
  List<Object?> get props => [
    name,
    industry,
    subscription,
    payment,
    settings,
    hasTaxProfile,
    business,
  ];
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
      firstName: parseFirstName(json['first_name']),
    );
  }

  /// Отзывает текущий токен на сервере (`204`).
  Future<void> logout() async {
    await _client.postJson('/v1/auth/logout');
  }

  /// Отзывает на сервере токен [token], которого уже нет в памяти сессии (после «Забыли код?» и стирания по неверным вводам): тот же
  /// маршрут, токен в заголовке только этого запроса.
  Future<void> revokeToken(String token) async {
    await _client.postJson('/v1/auth/logout', bearer: token);
  }

  Future<ClientProfile> me() async {
    final json = await _client.getJson('/v1/me');
    final name = json['name'];
    final industry = json['industry'];
    if (name is! String || name.isEmpty) throw const ApiBadResponse();
    return ClientProfile(
      name: name,
      industry: industry is String ? industry : '',
      subscription: SubscriptionInfo.fromJson(json['subscription']),
      payment: PaymentInfo.fromJson(json['payment']),
      settings: ClientSettings.fromJson(json['settings']),
      hasTaxProfile: json['tax_profile'] is Map<String, dynamic>,
      business: ClientBusinessProfile.fromJson(json['client_profile']),
    );
  }
}
