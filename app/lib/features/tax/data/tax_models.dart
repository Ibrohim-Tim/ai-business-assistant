import '../../../core/format/calendar_date.dart';

/// Метки суммы строки календаря: известна из учёта, оценка расчёта, суммы нет. Незнакомая метка читается как «суммы нет».
enum TaxAmountTag {
  known,
  estimate,
  unknown;

  static TaxAmountTag parse(Object? value) => switch (value) {
    'known' => known,
    'estimate' => estimate,
    _ => unknown,
  };
}

/// Статус периода года: закрыт, данные кончаются внутри периода или период ещё не начался. Незнакомый статус читается как «в процессе».
enum TaxPeriodStatus {
  closed,
  partial,
  future;

  static TaxPeriodStatus parse(Object? value) => switch (value) {
    'closed' => closed,
    'future' => future,
    _ => partial,
  };
}

class TaxPayment {
  TaxPayment.fromJson(Map<String, dynamic> json)
    : title = json['title'] as String,
      dueDate = _date(json['due_date'])!,
      amount = json['amount_kopecks'] as int?,
      tag = TaxAmountTag.parse(json['amount_tag']);

  final String title;
  final CalendarDate dueDate;
  final int? amount;
  final TaxAmountTag tag;
}

class TaxQuarter {
  TaxQuarter.fromJson(Map<String, dynamic> json)
    : key = json['key'] as String,
      label = json['label'] as String,
      status = TaxPeriodStatus.parse(json['status']),
      income = json['income_kopecks'] as int,
      accepted = json['accepted_kopecks'] as int,
      base = json['base_kopecks'] as int,
      tax = json['tax_kopecks'] as int,
      minTax = json['min_tax_kopecks'] as int,
      toPay = json['to_pay_kopecks'] as int,
      increment = json['increment_kopecks'] as int,
      minApplies = json['min_applies'] as bool;

  final String key;
  final String label;
  final TaxPeriodStatus status;
  final int income;
  final int accepted;
  final int base;
  final int tax;
  final int minTax;
  final int toPay;
  final int increment;
  final bool minApplies;
}

class TaxOverview {
  TaxOverview.fromJson(Map<String, dynamic> json)
    : asOf = _date(json['as_of']),
      year = json['year'] as int,
      rateBps = (json['profile'] as Map<String, dynamic>)['rate_bps'] as int,
      minTaxBps =
          (json['profile'] as Map<String, dynamic>)['min_tax_bps'] as int,
      nextPayment = json['next_payment'] == null
          ? null
          : TaxPayment.fromJson(json['next_payment'] as Map<String, dynamic>),
      quarters = _list(json['quarters'], TaxQuarter.fromJson),
      yearEstimate = json['year_estimate_kopecks'] as int,
      yearMinApplies = json['year_min_tax_applies'] as bool,
      yearExtra = json['year_extra_kopecks'] as int,
      yearDueDate = _date(json['year_due_date']),
      paidNote = json['paid_note'] as String? ?? '',
      disclaimer = json['disclaimer'] as String,
      questions = _strings(json['questions']),
      message = json['message'] as String?;

  final CalendarDate? asOf;
  final int year;
  final int rateBps;
  final int minTaxBps;
  final TaxPayment? nextPayment;
  final List<TaxQuarter> quarters;
  final int yearEstimate;
  final bool yearMinApplies;
  final int yearExtra;
  final CalendarDate? yearDueDate;
  final String paidNote;
  final String disclaimer;
  final List<String> questions;
  final String? message;
}

class TaxLine {
  TaxLine.fromJson(Map<String, dynamic> json)
    : category = json['category'] as String,
      amount = json['amount_kopecks'] as int;

  final String category;
  final int amount;
}

class TaxUsn {
  TaxUsn.fromJson(Map<String, dynamic> json)
    : asOf = _date(json['as_of']),
      period = json['period'] as String,
      label = json['label'] as String? ?? '',
      year = json['year'] as int? ?? 0,
      from = _date(json['from']),
      to = _date(json['to']),
      partial = json['partial'] as bool? ?? false,
      income = json['income_kopecks'] as int,
      expenses = json['expenses_kopecks'] as int,
      accepted = json['accepted_kopecks'] as int,
      base = json['base_kopecks'] as int,
      tax = json['tax_kopecks'] as int,
      minTax = json['min_tax_kopecks'] as int,
      toPay = json['to_pay_kopecks'] as int,
      minApplies = json['min_applies'] as bool,
      increment = json['increment_kopecks'] as int,
      paidNote = json['paid_note'] as String? ?? '',
      included = _list(json['included'], TaxLine.fromJson),
      excluded = _list(json['excluded'], TaxLine.fromJson),
      rateBps = json['rate_bps'] as int,
      minTaxBps = json['min_tax_bps'] as int,
      disclaimer = json['disclaimer'] as String,
      questions = _strings(json['questions']),
      message = json['message'] as String?;

  final CalendarDate? asOf;
  final String period;
  final String label;
  final int year;
  final CalendarDate? from;
  final CalendarDate? to;
  final bool partial;
  final int income;
  final int expenses;
  final int accepted;
  final int base;
  final int tax;
  final int minTax;
  final int toPay;
  final bool minApplies;
  final int increment;
  final String paidNote;
  final List<TaxLine> included;
  final List<TaxLine> excluded;
  final int rateBps;
  final int minTaxBps;
  final String disclaimer;
  final List<String> questions;
  final String? message;
}

class TaxCalendarItem {
  TaxCalendarItem.fromJson(Map<String, dynamic> json)
    : title = json['title'] as String,
      dueDate = _date(json['due_date'])!,
      isPayment = json['kind'] == 'payment',
      amount = json['amount_kopecks'] as int?,
      tag = TaxAmountTag.parse(json['amount_tag']),
      daysUntilDue = json['days_until_due'] as int;

  final String title;
  final CalendarDate dueDate;
  final bool isPayment;
  final int? amount;
  final TaxAmountTag tag;
  final int daysUntilDue;
}

class TaxCalendar {
  TaxCalendar.fromJson(Map<String, dynamic> json)
    : asOf = _date(json['as_of']),
      to = _date(json['to']),
      items = _list(json['items'], TaxCalendarItem.fromJson),
      disclaimer = json['disclaimer'] as String,
      message = json['message'] as String?;

  final CalendarDate? asOf;
  final CalendarDate? to;
  final List<TaxCalendarItem> items;
  final String disclaimer;
  final String? message;
}

CalendarDate? _date(Object? value) => value == null
    ? null
    : CalendarDate.tryParse(value as String) ??
          (throw const FormatException('Некорректная дата'));

List<T> _list<T>(Object? value, T Function(Map<String, dynamic>) parse) =>
    (value as List<dynamic>? ?? const [])
        .map((row) => parse(row as Map<String, dynamic>))
        .toList();

List<String> _strings(Object? value) =>
    (value as List<dynamic>? ?? const []).cast<String>();
