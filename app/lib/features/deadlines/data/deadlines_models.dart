import 'package:equatable/equatable.dart';

import '../../../core/format/calendar_date.dart';
import '../../../core/network/api_error.dart';

/// Один срок отчётности или налога (`items[]` в `GET /v1/reports/deadlines`).
///
/// Сервер ничего не пересчитывается клиентом: ближайшим считается то, что он отметил `is_nearest` (если в один день
/// несколько сроков, отмечены все), дни до срока берутся из `days_until_due`.
class DeadlineItem extends Equatable {
  const DeadlineItem({
    required this.title,
    required this.dueDate,
    required this.amountKopecks,
    required this.daysUntilDue,
    required this.isNearest,
  });

  final String title;
  final CalendarDate dueDate;

  /// `null`: сумма заранее неизвестна («неизвестно» не выдаётся за ноль).
  final int? amountKopecks;

  /// Дней до срока (0 — срок сегодня); `null`, пока дата данных неизвестна.
  final int? daysUntilDue;
  final bool isNearest;

  @override
  List<Object?> get props => [
    title,
    dueDate,
    amountKopecks,
    daysUntilDue,
    isNearest,
  ];
}

/// Ответ `GET /v1/reports/deadlines`: сроки не раньше `as_of` по хронологии. Пока `as_of == null` (синхронизации ещё не
/// было), сервер отдаёт все сроки без `days_until_due` и без `is_nearest`.
class DeadlinesReport extends Equatable {
  const DeadlinesReport({required this.asOf, required this.items});

  final CalendarDate? asOf;
  final List<DeadlineItem> items;

  bool get isEmpty => items.isEmpty;

  @override
  List<Object?> get props => [asOf, items];

  /// Строгий разбор: любое расхождение с контрактом (нет ключа, не тот тип, дни при неизвестной дате данных или без
  /// неё при известной, отрицательные сумма или дни) — [ApiBadResponse], а не догадки.
  factory DeadlinesReport.fromJson(Map<String, dynamic> json) {
    if (!json.containsKey('as_of')) throw const ApiBadResponse();
    final rawAsOf = json['as_of'];
    CalendarDate? asOf;
    if (rawAsOf != null) {
      if (rawAsOf is! String) throw const ApiBadResponse();
      asOf = CalendarDate.tryParse(rawAsOf);
      if (asOf == null) throw const ApiBadResponse();
    }
    final rawItems = json['items'];
    if (rawItems is! List) throw const ApiBadResponse();
    final items = <DeadlineItem>[];
    for (final raw in rawItems) {
      if (raw is! Map<String, dynamic>) throw const ApiBadResponse();
      items.add(_item(raw, hasAsOf: asOf != null));
    }
    return DeadlinesReport(asOf: asOf, items: List.unmodifiable(items));
  }

  static DeadlineItem _item(
    Map<String, dynamic> json, {
    required bool hasAsOf,
  }) {
    final title = json['title'];
    if (title is! String || title.trim().isEmpty) throw const ApiBadResponse();
    final rawDate = json['due_date'];
    if (rawDate is! String) throw const ApiBadResponse();
    final dueDate = CalendarDate.tryParse(rawDate);
    if (dueDate == null) throw const ApiBadResponse();

    if (!json.containsKey('amount_kopecks')) throw const ApiBadResponse();
    final amount = json['amount_kopecks'];
    if (amount != null && (amount is! int || amount < 0)) {
      throw const ApiBadResponse();
    }

    if (!json.containsKey('days_until_due')) throw const ApiBadResponse();
    final days = json['days_until_due'];
    if (days != null && (days is! int || days < 0)) {
      throw const ApiBadResponse();
    }
    // Дни есть тогда и только тогда, когда известна дата данных.
    if (hasAsOf != (days != null)) throw const ApiBadResponse();

    final nearest = json['is_nearest'];
    if (nearest is! bool) throw const ApiBadResponse();
    // Без даты данных «ближайшего» нет: прошлое от будущего не отделить.
    if (!hasAsOf && nearest) throw const ApiBadResponse();

    return DeadlineItem(
      title: title,
      dueDate: dueDate,
      amountKopecks: amount as int?,
      daysUntilDue: days as int?,
      isNearest: nearest,
    );
  }
}
