import 'package:equatable/equatable.dart';

import '../../../core/format/calendar_date.dart';

/// Статус подписки из `GET /v1/me`. Незнакомое значение не роняет экран: решает сервер, интерфейс не блокируется
/// (отчёты сервер всё равно закроет ответом `403`).
enum SubscriptionStatus {
  active,
  expired,
  none,
  unknown;

  /// Подписка не действует, и приложение показывает «Оплата истекла»: истекла или не оформлена. Для `unknown` и для
  /// отсутствующего поля `false`.
  bool get closesAccess => this == expired || this == none;

  static SubscriptionStatus parse(Object? value) => switch (value) {
    'active' => active,
    'expired' => expired,
    'none' => none,
    _ => unknown,
  };
}

/// Поле `subscription` ответа `/me`: статус и дата «оплачено до» (нет даты — подписка не оформлялась или значение не
/// разобралось).
class SubscriptionInfo extends Equatable {
  const SubscriptionInfo({required this.status, this.paidUntil});

  final SubscriptionStatus status;
  final CalendarDate? paidUntil;

  /// Разбор поля. Любая форма, кроме JSON-объекта, даёт `null` (сервер без поля подписки): ничего не блокируется.
  static SubscriptionInfo? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final paid = json['paid_until'];
    return SubscriptionInfo(
      status: SubscriptionStatus.parse(json['status']),
      paidUntil: paid is String ? CalendarDate.tryParse(paid) : null,
    );
  }

  SubscriptionInfo withStatus(SubscriptionStatus next) =>
      SubscriptionInfo(status: next, paidUntil: paidUntil);

  @override
  List<Object?> get props => [status, paidUntil];
}

/// Поле `payment` ответа `/me`: реквизиты оплаты. Любое поле может не прийти; значение не того типа, пустая строка и
/// сумма не больше нуля считаются «не пришло».
class PaymentInfo extends Equatable {
  const PaymentInfo({this.sbpPhone, this.amountRub, this.supportContact});

  static const PaymentInfo empty = PaymentInfo();

  final String? sbpPhone;
  final int? amountRub;
  final String? supportContact;

  bool get isEmpty =>
      sbpPhone == null && amountRub == null && supportContact == null;

  static String? _text(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static int? _rubles(Object? value) {
    final n = switch (value) {
      int() => value,
      double() when value == value.roundToDouble() => value.toInt(),
      _ => null,
    };
    return n != null && n > 0 ? n : null;
  }

  /// Разбор поля; не объект (или поля нет) — пустой набор реквизитов.
  static PaymentInfo fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return empty;
    return PaymentInfo(
      sbpPhone: _text(json['sbp_phone']),
      amountRub: _rubles(json['amount_rub']),
      supportContact: _text(json['support_contact']),
    );
  }

  @override
  List<Object?> get props => [sbpPhone, amountRub, supportContact];
}
