import 'package:equatable/equatable.dart';

import '../../../core/format/calendar_date.dart';
import '../../../core/network/api_error.dart';
import '../../../core/network/json_read.dart';

// Ответы `GET /v1/charts/series` (бэкенд `reports/charts.go`). Разбор строгий, как у остальных отчётов: любое расхождение с
// контрактом (нет ключа, не тот тип, не та метрика, битая дата, пустые тексты) — [ApiBadResponse], а не догадки. Деньги целыми
// копейками, `null` у суммы значит «неизвестно» (не ноль). Строки `summary_text` и `speech_text` собирает сервер, приложение
// показывает их как есть.

/// Период ответа (`period`): месяц и его границы; `partial` — месяц ещё не закончился.
class ChartPeriod extends Equatable {
  const ChartPeriod({
    required this.key,
    required this.from,
    required this.to,
    required this.partial,
  });

  final String key;
  final CalendarDate from;
  final CalendarDate to;
  final bool partial;

  @override
  List<Object?> get props => [key, from, to, partial];
}

/// Точка ряда «Деньги на счёте»: остаток на последний снимок месяца. Нет значения — `null` у суммы и даты.
class BalancePoint extends Equatable {
  const BalancePoint({
    required this.key,
    required this.label,
    required this.partial,
    required this.date,
    required this.valueKopecks,
  });

  final String key;
  final String label;
  final bool partial;
  final CalendarDate? date;
  final int? valueKopecks;

  @override
  List<Object?> get props => [key, label, partial, date, valueKopecks];
}

/// Состав остатка (`breakdown` ответа «Деньги на счёте»): расчётный счёт и деньги в пути (в сумме дают остаток), касса отдельно (в остаток не
/// входит) и сумма вместе с кассой. Каждая часть может отсутствовать; приложение ничего не пересчитывает и не достраивает.
class MoneyBreakdown extends Equatable {
  const MoneyBreakdown({this.account, this.transit, this.cash, this.withCash});

  final int? account;
  final int? transit;
  final int? cash;
  final int? withCash;

  /// Есть что показывать: хотя бы одна часть пришла.
  bool get isEmpty =>
      account == null && transit == null && cash == null && withCash == null;

  @override
  List<Object?> get props => [account, transit, cash, withCash];

  /// Терпимый разбор: нет ключа, не объект или пустой объект дают `null` (карточка не показывается, остальное не ломается), поле не из
  /// целого читается как «нет».
  static MoneyBreakdown? tryParse(Object? raw) {
    if (raw is! Map) return null;
    int? part(String key) {
      final v = raw[key];
      return v is int ? v : null;
    }

    final b = MoneyBreakdown(
      account: part('account_kopecks'),
      transit: part('transit_kopecks'),
      cash: part('cash_kopecks'),
      withCash: part('with_cash_kopecks'),
    );
    return b.isEmpty ? null : b;
  }
}

class BalanceChart extends Equatable {
  const BalanceChart({
    required this.asOf,
    required this.period,
    required this.balanceKopecks,
    required this.dataFrom,
    required this.points,
    required this.summaryText,
    required this.speechText,
    this.withdrawalsNote,
    this.breakdown,
  });

  final CalendarDate? asOf;
  final ChartPeriod? period;

  /// Состав остатка и касса (`breakdown`); `null`, пока показывать нечего.
  final MoneyBreakdown? breakdown;

  /// Изъятия из кассы за месяцы ряда и пояснение (`withdrawals_note`); `null`, пока сумма равна нулю.
  final String? withdrawalsNote;

  /// Остаток на `as_of`; `null`, пока снимков нет.
  final int? balanceKopecks;
  final CalendarDate? dataFrom;
  final List<BalancePoint> points;
  final String summaryText;
  final String speechText;

  /// Есть хотя бы одно значение, которое можно нарисовать.
  bool get hasValues => points.any((p) => p.valueKopecks != null);

  @override
  List<Object?> get props => [
    asOf,
    period,
    balanceKopecks,
    dataFrom,
    points,
    summaryText,
    speechText,
    withdrawalsNote,
    breakdown,
  ];

  factory BalanceChart.fromJson(Map<String, dynamic> json) {
    _metric(json, 'balance');
    return BalanceChart(
      asOf: _dateOrNull(json, 'as_of'),
      period: _periodOrNull(json),
      balanceKopecks: _intOrNull(json, 'balance_kopecks'),
      dataFrom: _dateOrNull(json, 'data_from'),
      points: _list(json, 'points', _balancePoint),
      summaryText: _text(json, 'summary_text'),
      speechText: _text(json, 'speech_text'),
      withdrawalsNote: _withdrawalsNote(json),
      breakdown: MoneyBreakdown.tryParse(json['breakdown']),
    );
  }

  /// Текст примечания; нет ключа, не объект или пустой текст дают `null` (примечание не показывается, остальное не ломается).
  static String? _withdrawalsNote(Map<String, dynamic> json) {
    final raw = json['withdrawals_note'];
    if (raw is! Map) return null;
    final text = raw['text'];
    return text is String && text.trim().isNotEmpty ? text : null;
  }

  static BalancePoint _balancePoint(Map<String, dynamic> p) {
    final value = _intOrNull(p, 'value_kopecks');
    final date = _dateOrNull(p, 'date');
    if ((value == null) != (date == null)) throw const ApiBadResponse();
    return BalancePoint(
      key: _monthKey(p),
      label: _text(p, 'label'),
      partial: _bool(p, 'partial'),
      date: date,
      valueKopecks: value,
    );
  }
}

/// Точка «Доходы, расходы, прибыль»: все три суммы `null` для месяца до первого снимка.
class CashflowPoint extends Equatable {
  const CashflowPoint({
    required this.key,
    required this.label,
    required this.partial,
    required this.incomeKopecks,
    required this.expenseKopecks,
    required this.profitKopecks,
  });

  final String key;
  final String label;
  final bool partial;
  final int? incomeKopecks;
  final int? expenseKopecks;
  final int? profitKopecks;

  bool get hasValues => incomeKopecks != null;

  @override
  List<Object?> get props => [
    key,
    label,
    partial,
    incomeKopecks,
    expenseKopecks,
    profitKopecks,
  ];
}

class CashflowChart extends Equatable {
  const CashflowChart({
    required this.asOf,
    required this.period,
    required this.dataFrom,
    required this.points,
    required this.summaryText,
    required this.speechText,
  });

  final CalendarDate? asOf;
  final ChartPeriod? period;
  final CalendarDate? dataFrom;
  final List<CashflowPoint> points;
  final String summaryText;
  final String speechText;

  bool get hasValues => points.any((p) => p.hasValues);

  @override
  List<Object?> get props => [
    asOf,
    period,
    dataFrom,
    points,
    summaryText,
    speechText,
  ];

  factory CashflowChart.fromJson(Map<String, dynamic> json) {
    _metric(json, 'cashflow');
    return CashflowChart(
      asOf: _dateOrNull(json, 'as_of'),
      period: _periodOrNull(json),
      dataFrom: _dateOrNull(json, 'data_from'),
      points: _list(json, 'points', _cashflowPoint),
      summaryText: _text(json, 'summary_text'),
      speechText: _text(json, 'speech_text'),
    );
  }

  static CashflowPoint _cashflowPoint(Map<String, dynamic> p) {
    final income = _intOrNull(p, 'income_kopecks');
    final expense = _intOrNull(p, 'expense_kopecks');
    final profit = _intOrNull(p, 'profit_kopecks');
    // три суммы либо все есть, либо все неизвестны; прибыль равна доходам минус расходам
    if ((income == null) != (expense == null) ||
        (income == null) != (profit == null)) {
      throw const ApiBadResponse();
    }
    if (income != null && profit != income - expense!) {
      throw const ApiBadResponse();
    }
    return CashflowPoint(
      key: _monthKey(p),
      label: _text(p, 'label'),
      partial: _bool(p, 'partial'),
      incomeKopecks: income,
      expenseKopecks: expense,
      profitKopecks: profit,
    );
  }
}

/// Статья расходов месяца. [other] — свёртка «Остальные статьи», [count] — сколько статей в ней.
class ExpenseItem extends Equatable {
  const ExpenseItem({
    required this.category,
    required this.other,
    required this.count,
    required this.amountKopecks,
    required this.shareBps,
    required this.previousAmountKopecks,
    required this.changeKopecks,
    required this.changeBps,
  });

  final String category;
  final bool other;
  final int count;
  final int amountKopecks;
  final int shareBps;
  final int previousAmountKopecks;
  final int changeKopecks;
  final int? changeBps;

  @override
  List<Object?> get props => [
    category,
    other,
    count,
    amountKopecks,
    shareBps,
    previousAmountKopecks,
    changeKopecks,
    changeBps,
  ];
}

/// Предыдущий период, с которым сравнены статьи (`previous`): для незаконченного месяца это срез прошлого месяца с 1-го по то
/// же число, а не весь прошлый месяц. Итог, разница и граница периода — как отдал сервер.
class ExpensesPrevious extends Equatable {
  const ExpensesPrevious({
    required this.period,
    required this.totalKopecks,
    required this.changeKopecks,
    required this.changeBps,
  });

  final ChartPeriod period;
  final int totalKopecks;
  final int changeKopecks;

  /// Относительная разница итога в сотых долях процента; `null`, если раньше было 0.
  final int? changeBps;

  @override
  List<Object?> get props => [period, totalKopecks, changeKopecks, changeBps];
}

class ExpensesChart extends Equatable {
  const ExpensesChart({
    required this.asOf,
    required this.period,
    required this.dataFrom,
    required this.totalKopecks,
    required this.items,
    required this.summaryText,
    required this.speechText,
    this.previous,
  });

  final CalendarDate? asOf;
  final ChartPeriod? period;
  final CalendarDate? dataFrom;
  final int? totalKopecks;
  final List<ExpenseItem> items;
  final String summaryText;
  final String speechText;

  /// Предыдущий период сравнения; `null`, пока `as_of` неизвестен.
  final ExpensesPrevious? previous;

  /// Нечего рисовать: статей нет или сумма не положительна (возвраты).
  bool get hasValues =>
      items.isNotEmpty && items.any((i) => i.amountKopecks > 0);

  @override
  List<Object?> get props => [
    asOf,
    period,
    dataFrom,
    totalKopecks,
    items,
    summaryText,
    speechText,
    previous,
  ];

  factory ExpensesChart.fromJson(Map<String, dynamic> json) {
    _metric(json, 'expenses_by_category');
    return ExpensesChart(
      asOf: _dateOrNull(json, 'as_of'),
      period: _periodOrNull(json),
      dataFrom: _dateOrNull(json, 'data_from'),
      totalKopecks: _intOrNull(json, 'total_kopecks'),
      items: _list(json, 'items', _item),
      summaryText: _text(json, 'summary_text'),
      speechText: _text(json, 'speech_text'),
      previous: _previous(json),
    );
  }

  static ExpensesPrevious? _previous(Map<String, dynamic> json) {
    if (!json.containsKey('previous')) throw const ApiBadResponse();
    final raw = json['previous'];
    if (raw == null) return null;
    if (raw is! Map<String, dynamic>) throw const ApiBadResponse();
    final period = _periodOrNull(raw);
    if (period == null) throw const ApiBadResponse();
    return ExpensesPrevious(
      period: period,
      totalKopecks: _int(raw, 'total_kopecks'),
      changeKopecks: _int(raw, 'change_kopecks'),
      changeBps: _intOrNull(raw, 'change_bps'),
    );
  }

  static ExpenseItem _item(Map<String, dynamic> i) {
    final count = _int(i, 'count');
    if (count < 0) throw const ApiBadResponse();
    return ExpenseItem(
      category: _text(i, 'category'),
      other: _bool(i, 'other'),
      count: count,
      amountKopecks: _int(i, 'amount_kopecks'),
      shareBps: _int(i, 'share_bps'),
      previousAmountKopecks: _int(i, 'previous_amount_kopecks'),
      changeKopecks: _int(i, 'change_kopecks'),
      changeBps: _intOrNull(i, 'change_bps'),
    );
  }
}

/// Корзина возраста дебиторки. Ключи: `current`, `overdue_1_30`, `overdue_31_60`, `overdue_60_plus`, `no_due_date`,
/// `unknown`.
class AgingBucket extends Equatable {
  const AgingBucket({
    required this.key,
    required this.amountKopecks,
    required this.count,
  });

  final String key;
  final int amountKopecks;
  final int count;

  @override
  List<Object?> get props => [key, amountKopecks, count];
}

class AgingChart extends Equatable {
  const AgingChart({
    required this.asOf,
    required this.totalKopecks,
    required this.buckets,
    required this.overdueKopecks,
    required this.summaryText,
    required this.speechText,
  });

  final CalendarDate? asOf;
  final int totalKopecks;
  final List<AgingBucket> buckets;
  final int? overdueKopecks;
  final String summaryText;
  final String speechText;

  bool get hasValues => buckets.any((b) => b.amountKopecks > 0);

  @override
  List<Object?> get props => [
    asOf,
    totalKopecks,
    buckets,
    overdueKopecks,
    summaryText,
    speechText,
  ];

  factory AgingChart.fromJson(Map<String, dynamic> json) {
    _metric(json, 'receivables_aging');
    return AgingChart(
      asOf: _dateOrNull(json, 'as_of'),
      totalKopecks: _int(json, 'total_kopecks'),
      buckets: _list(
        json,
        'buckets',
        (b) => AgingBucket(
          key: _text(b, 'key'),
          amountKopecks: _int(b, 'amount_kopecks'),
          count: _int(b, 'count'),
        ),
      ),
      overdueKopecks: _intOrNull(json, 'overdue_kopecks'),
      summaryText: _text(json, 'summary_text'),
      speechText: _text(json, 'speech_text'),
    );
  }
}

/// Шесть корзин возраста дебиторки (`bucket`): закрытый список. Путь списка должников строится только из этих ключей.
const List<String> agingBucketKeys = [
  'current',
  'overdue_1_30',
  'overdue_31_60',
  'overdue_60_plus',
  'no_due_date',
  'unknown',
];

/// Должник корзины: все его долги корзины сложены. [dueDate] — самый ранний срок, [daysOverdue] — наибольшая просрочка;
/// у корзины «срок не указан» оба `null`, у корзины «возраст не определён» срок есть, а просрочки нет.
class Debtor extends Equatable {
  const Debtor({
    required this.name,
    required this.amountKopecks,
    required this.dueDate,
    required this.daysOverdue,
  });

  final String name;
  final int amountKopecks;
  final CalendarDate? dueDate;
  final int? daysOverdue;

  @override
  List<Object?> get props => [name, amountKopecks, dueDate, daysOverdue];
}

/// Должники, не вошедшие в список: сколько их и на какую сумму.
class DebtorsMore extends Equatable {
  const DebtorsMore({required this.count, required this.amountKopecks});

  final int count;
  final int amountKopecks;

  @override
  List<Object?> get props => [count, amountKopecks];
}

/// Список должников одной корзины (`metric=receivables_debtors`). [totalKopecks] равен сумме корзины на графике «Кто должен»,
/// а сумма строк плюс [more] равна ему до копейки. [debtsCount] — число долгов (как `count` корзины), [debtorsCount] — число
/// должников.
class DebtorsChart extends Equatable {
  const DebtorsChart({
    required this.asOf,
    required this.bucket,
    required this.totalKopecks,
    required this.debtsCount,
    required this.debtorsCount,
    required this.items,
    required this.more,
    required this.summaryText,
    required this.speechText,
  });

  final CalendarDate? asOf;
  final String bucket;
  final int totalKopecks;
  final int debtsCount;
  final int debtorsCount;
  final List<Debtor> items;
  final DebtorsMore? more;
  final String summaryText;
  final String speechText;

  /// В корзине нет ни одного долга.
  bool get isEmpty => debtsCount == 0;

  @override
  List<Object?> get props => [
    asOf,
    bucket,
    totalKopecks,
    debtsCount,
    debtorsCount,
    items,
    more,
    summaryText,
    speechText,
  ];

  factory DebtorsChart.fromJson(Map<String, dynamic> json) {
    _metric(json, 'receivables_debtors');
    final bucket = json['bucket'];
    if (bucket is! String || !agingBucketKeys.contains(bucket)) {
      throw const ApiBadResponse();
    }
    final items = _list(json, 'items', (i) {
      final name = i['name'];
      if (name is! String || name.trim().isEmpty) throw const ApiBadResponse();
      final due = _dateOrNull(i, 'due_date');
      final days = _intOrNull(i, 'days_overdue');
      if (days != null && (days < 0 || due == null)) {
        throw const ApiBadResponse();
      }
      return Debtor(
        name: name,
        amountKopecks: _int(i, 'amount_kopecks'),
        dueDate: due,
        daysOverdue: days,
      );
    });
    final rawMore = json['more'];
    if (!json.containsKey('more')) throw const ApiBadResponse();
    DebtorsMore? more;
    if (rawMore != null) {
      if (rawMore is! Map<String, dynamic>) throw const ApiBadResponse();
      more = DebtorsMore(
        count: _int(rawMore, 'count'),
        amountKopecks: _int(rawMore, 'amount_kopecks'),
      );
      if (more.count < 1) throw const ApiBadResponse();
    }
    final total = _int(json, 'total_kopecks');
    final debtors = _int(json, 'debtors_count');
    // контракт: строки и остаток дают итог корзины до копейки и всех должников
    final shown = items.fold<int>(0, (sum, d) => sum + d.amountKopecks);
    if (shown + (more?.amountKopecks ?? 0) != total ||
        items.length + (more?.count ?? 0) != debtors) {
      throw const ApiBadResponse();
    }
    return DebtorsChart(
      asOf: _dateOrNull(json, 'as_of'),
      bucket: bucket,
      totalKopecks: total,
      debtsCount: _int(json, 'debts_count'),
      debtorsCount: debtors,
      items: items,
      more: more,
      summaryText: _text(json, 'summary_text'),
      speechText: _text(json, 'speech_text'),
    );
  }
}

/// Неделя окна платежей: [days] дней с [from] (последняя короче). [unknownAmountCount] — сроки без известной суммы.
class PaymentsWeek extends Equatable {
  const PaymentsWeek({
    required this.from,
    required this.to,
    required this.days,
    required this.amountKopecks,
    required this.unknownAmountCount,
  });

  final CalendarDate from;
  final CalendarDate to;
  final int days;
  final int amountKopecks;
  final int unknownAmountCount;

  @override
  List<Object?> get props => [
    from,
    to,
    days,
    amountKopecks,
    unknownAmountCount,
  ];
}

class PaymentsChart extends Equatable {
  const PaymentsChart({
    required this.asOf,
    required this.windowFrom,
    required this.windowTo,
    required this.weeks,
    required this.totalKopecks,
    required this.unknownAmountCount,
    required this.overdueKopecks,
    required this.overdueCount,
    required this.undatedKopecks,
    required this.undatedCount,
    required this.summaryText,
    required this.speechText,
  });

  final CalendarDate? asOf;
  final CalendarDate? windowFrom;
  final CalendarDate? windowTo;
  final List<PaymentsWeek> weeks;
  final int? totalKopecks;
  final int unknownAmountCount;
  final int? overdueKopecks;
  final int overdueCount;
  final int? undatedKopecks;
  final int undatedCount;
  final String summaryText;
  final String speechText;

  /// Нечего рисовать: недель нет или в них нет ни сумм, ни сроков без суммы.
  bool get hasValues =>
      weeks.any((w) => w.amountKopecks > 0 || w.unknownAmountCount > 0);

  @override
  List<Object?> get props => [
    asOf,
    windowFrom,
    windowTo,
    weeks,
    totalKopecks,
    unknownAmountCount,
    overdueKopecks,
    overdueCount,
    undatedKopecks,
    undatedCount,
    summaryText,
    speechText,
  ];

  factory PaymentsChart.fromJson(Map<String, dynamic> json) {
    _metric(json, 'payments_30d');
    return PaymentsChart(
      asOf: _dateOrNull(json, 'as_of'),
      windowFrom: _dateOrNull(json, 'window_from'),
      windowTo: _dateOrNull(json, 'window_to'),
      weeks: _list(json, 'weeks', _week),
      totalKopecks: _intOrNull(json, 'total_kopecks'),
      unknownAmountCount: _int(json, 'unknown_amount_count'),
      overdueKopecks: _intOrNull(json, 'overdue_kopecks'),
      overdueCount: _int(json, 'overdue_count'),
      undatedKopecks: _intOrNull(json, 'undated_kopecks'),
      undatedCount: _int(json, 'undated_count'),
      summaryText: _text(json, 'summary_text'),
      speechText: _text(json, 'speech_text'),
    );
  }

  static PaymentsWeek _week(Map<String, dynamic> w) {
    final days = _int(w, 'days');
    final count = _int(w, 'unknown_amount_count');
    if (days < 1 || count < 0) throw const ApiBadResponse();
    return PaymentsWeek(
      from: _date(w, 'from'),
      to: _date(w, 'to'),
      days: days,
      amountKopecks: _int(w, 'amount_kopecks'),
      unknownAmountCount: count,
    );
  }
}

// ---- разбор полей

void _metric(Map<String, dynamic> json, String expected) {
  if (json['metric'] != expected) throw const ApiBadResponse();
}

// Помощники разбора: общие строгие из core/network/json_read.dart; ключ с `null` обязателен (отсутствие ключа — повреждённый ответ).
int _int(Map<String, dynamic> json, String key) => readInt(json, key);

/// Ключ обязателен: его отсутствие — нарушение контракта; `null` — «неизвестно».
int? _intOrNull(Map<String, dynamic> json, String key) =>
    readIntOrNull(json, key, keyRequired: true);

bool _bool(Map<String, dynamic> json, String key) => readBool(json, key);

/// Непустая строка без крайних пробелов в счёт (текст показывается как пришёл).
String _text(Map<String, dynamic> json, String key) => readText(json, key);

CalendarDate _date(Map<String, dynamic> json, String key) =>
    readDate(json, key);

CalendarDate? _dateOrNull(Map<String, dynamic> json, String key) =>
    readDateOrNull(json, key, keyRequired: true);

List<T> _list<T>(
  Map<String, dynamic> json,
  String key,
  T Function(Map<String, dynamic>) parse,
) => readList(json, key, parse);

/// Ключ месяца «ГГГГ-ММ».
String _monthKey(Map<String, dynamic> json) {
  final v = json['key'];
  if (v is! String || !RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(v)) {
    throw const ApiBadResponse();
  }
  return v;
}

ChartPeriod? _periodOrNull(Map<String, dynamic> json) {
  if (!json.containsKey('period')) throw const ApiBadResponse();
  final raw = json['period'];
  if (raw == null) return null;
  if (raw is! Map<String, dynamic>) throw const ApiBadResponse();
  return ChartPeriod(
    key: _monthKey(raw),
    from: _date(raw, 'from'),
    to: _date(raw, 'to'),
    partial: _bool(raw, 'partial'),
  );
}
