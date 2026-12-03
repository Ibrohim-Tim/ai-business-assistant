import 'package:equatable/equatable.dart';

import '../../../core/format/calendar_date.dart';
import '../../../core/network/api_error.dart';

/// Диапазон экрана «Расходы»: месяц, год или всё время.
enum ExpensesRange {
  month('month', 'Месяц'),
  year('year', 'Год'),
  all('all', 'Всё');

  const ExpensesRange(this.key, this.label);

  final String key;
  final String label;
}

/// Разбивка списка статьи: по поставщикам или по платежам.
enum ExpensesBreakdown {
  suppliers('suppliers', 'По поставщикам'),
  payments('payments', 'По платежам');

  const ExpensesBreakdown(this.key, this.label);

  final String key;
  final String label;
}

// Разбор тела ответа: нет обязательного ключа или тип не тот — ApiBadResponse (ошибка секции). Числа, доли и тексты считает сервер,
// приложение их не пересчитывает.

Map<String, dynamic> _map(Object? v) {
  if (v is Map<String, dynamic>) return v;
  throw const ApiBadResponse();
}

List<Map<String, dynamic>> _list(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is! List) throw const ApiBadResponse();
  return [for (final e in v) _map(e)];
}

String _text(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is String) return v;
  throw const ApiBadResponse();
}

int _int(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is int) return v;
  throw const ApiBadResponse();
}

int? _intOrNull(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v == null) return null;
  if (v is int) return v;
  throw const ApiBadResponse();
}

bool _bool(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is bool) return v;
  throw const ApiBadResponse();
}

CalendarDate? _date(Map<String, dynamic> json, String key) {
  final v = json[key];
  return v is String ? CalendarDate.tryParse(v) : null;
}

/// Направление изменения статьи к прошлому периоду; незнакомое значение читается как «нет сравнения».
enum ChangeDirection {
  up,
  down,
  flat,
  fresh,
  none;

  static ChangeDirection parse(Object? v) => switch (v) {
    'up' => up,
    'down' => down,
    'flat' => flat,
    'new' => fresh,
    _ => none,
  };
}

/// Сравнение с прошлым окном той же длины: фраза готовая («На 9% меньше, чем в октябре»).
class ExpensesComparison extends Equatable {
  const ExpensesComparison({
    required this.label,
    required this.totalKopecks,
    required this.changeKopecks,
    required this.changeBps,
    required this.phrase,
  });

  factory ExpensesComparison.fromJson(Map<String, dynamic> json) =>
      ExpensesComparison(
        label: _text(json, 'label'),
        totalKopecks: _int(json, 'total_kopecks'),
        changeKopecks: _int(json, 'change_kopecks'),
        changeBps: _intOrNull(json, 'change_bps'),
        phrase: _text(json, 'phrase'),
      );

  final String label;
  final int totalKopecks;
  final int changeKopecks;
  final int? changeBps;
  final String phrase;

  @override
  List<Object?> get props => [
    label,
    totalKopecks,
    changeKopecks,
    changeBps,
    phrase,
  ];
}

/// Строка списка статей.
class ExpenseCategoryRow extends Equatable {
  const ExpenseCategoryRow({
    required this.name,
    required this.colorRank,
    required this.needsReview,
    required this.amountKopecks,
    required this.shareBps,
    required this.changeKopecks,
    required this.changeBps,
    required this.direction,
  });

  factory ExpenseCategoryRow.fromJson(Map<String, dynamic> json) =>
      ExpenseCategoryRow(
        name: _text(json, 'name'),
        colorRank: _int(json, 'color_rank'),
        needsReview: _bool(json, 'needs_review'),
        amountKopecks: _int(json, 'amount_kopecks'),
        shareBps: _int(json, 'share_bps'),
        changeKopecks: _intOrNull(json, 'change_kopecks'),
        changeBps: _intOrNull(json, 'change_bps'),
        direction: ChangeDirection.parse(json['direction']),
      );

  final String name;
  final int colorRank;
  final bool needsReview;
  final int amountKopecks;
  final int shareBps;
  final int? changeKopecks;
  final int? changeBps;
  final ChangeDirection direction;

  @override
  List<Object?> get props => [
    name,
    colorRank,
    needsReview,
    amountKopecks,
    shareBps,
    changeKopecks,
    changeBps,
    direction,
  ];
}

/// Свёрнутые мелкие статьи: «Остальное (N)».
class ExpenseOther extends Equatable {
  const ExpenseOther({
    required this.count,
    required this.amountKopecks,
    required this.shareBps,
  });

  factory ExpenseOther.fromJson(Map<String, dynamic> json) => ExpenseOther(
    count: _int(json, 'count'),
    amountKopecks: _int(json, 'amount_kopecks'),
    shareBps: _int(json, 'share_bps'),
  );

  final int count;
  final int amountKopecks;
  final int shareBps;

  @override
  List<Object?> get props => [count, amountKopecks, shareBps];
}

/// Расходы без категории: желтая плашка «N% расходов без категории · Проверить».
class ExpenseUncategorized extends Equatable {
  const ExpenseUncategorized({
    required this.shareBps,
    required this.totalKopecks,
  });

  factory ExpenseUncategorized.fromJson(Map<String, dynamic> json) =>
      ExpenseUncategorized(
        shareBps: _int(json, 'share_bps'),
        totalKopecks: _int(json, 'total_kopecks'),
      );

  final int shareBps;
  final int totalKopecks;

  @override
  List<Object?> get props => [shareBps, totalKopecks];
}

/// Ответ `GET /v1/reports/expenses/overview`. Пока у клиента нет данных, [totalKopecks] и [asOf] пусты.
class ExpensesOverview extends Equatable {
  const ExpensesOverview({
    required this.asOf,
    required this.periodKey,
    required this.periodLabel,
    required this.totalKopecks,
    required this.comparison,
    required this.categories,
    required this.other,
    required this.uncategorized,
    required this.summaryText,
    required this.speechText,
  });

  factory ExpensesOverview.fromJson(Map<String, dynamic> json) {
    final period = json['period'];
    final comparison = json['comparison'];
    final other = json['other'];
    final uncategorized = json['uncategorized'];
    return ExpensesOverview(
      asOf: _date(json, 'as_of'),
      periodKey: period == null ? null : _text(_map(period), 'key'),
      periodLabel: _text(json, 'period_label'),
      totalKopecks: _intOrNull(json, 'total_kopecks'),
      comparison: comparison == null
          ? null
          : ExpensesComparison.fromJson(_map(comparison)),
      categories: [
        for (final c in _list(json, 'categories'))
          ExpenseCategoryRow.fromJson(c),
      ],
      other: other == null ? null : ExpenseOther.fromJson(_map(other)),
      uncategorized: uncategorized == null
          ? null
          : ExpenseUncategorized.fromJson(_map(uncategorized)),
      summaryText: _text(json, 'summary_text'),
      speechText: _text(json, 'speech_text'),
    );
  }

  final CalendarDate? asOf;
  final String? periodKey;
  final String periodLabel;
  final int? totalKopecks;
  final ExpensesComparison? comparison;
  final List<ExpenseCategoryRow> categories;
  final ExpenseOther? other;
  final ExpenseUncategorized? uncategorized;
  final String summaryText;
  final String speechText;

  /// Есть что показывать кольцом и списком.
  bool get hasSpending => (totalKopecks ?? 0) != 0 && categories.isNotEmpty;

  @override
  List<Object?> get props => [
    asOf,
    periodKey,
    periodLabel,
    totalKopecks,
    comparison,
    categories,
    other,
    uncategorized,
    summaryText,
    speechText,
  ];
}

/// Столбец месяца на экране статьи.
class CategoryMonth extends Equatable {
  const CategoryMonth({
    required this.key,
    required this.label,
    required this.amountKopecks,
    required this.selected,
    required this.partial,
  });

  factory CategoryMonth.fromJson(Map<String, dynamic> json) => CategoryMonth(
    key: _text(json, 'key'),
    label: _text(json, 'label'),
    amountKopecks: _int(json, 'amount_kopecks'),
    selected: _bool(json, 'selected'),
    partial: _bool(json, 'partial'),
  );

  final String key;
  final String label;
  final int amountKopecks;
  final bool selected;
  final bool partial;

  @override
  List<Object?> get props => [key, label, amountKopecks, selected, partial];
}

/// Поставщик в разбивке «По поставщикам».
class SupplierRow extends Equatable {
  const SupplierRow({
    required this.counterparty,
    required this.amountKopecks,
    required this.shareBps,
  });

  factory SupplierRow.fromJson(Map<String, dynamic> json) => SupplierRow(
    counterparty: _text(json, 'counterparty'),
    amountKopecks: _int(json, 'amount_kopecks'),
    shareBps: _int(json, 'share_bps'),
  );

  final String counterparty;
  final int amountKopecks;
  final int shareBps;

  @override
  List<Object?> get props => [counterparty, amountKopecks, shareBps];
}

/// Платёж: в списке статьи и в списке «Требует проверки» (ключ нужен для назначения категории).
class PaymentRow extends Equatable {
  const PaymentRow({
    required this.key,
    required this.date,
    required this.counterparty,
    required this.docKind,
    required this.amountKopecks,
  });

  factory PaymentRow.fromJson(Map<String, dynamic> json) {
    final date = _date(json, 'date');
    if (date == null) throw const ApiBadResponse();
    final key = json['key'];
    return PaymentRow(
      key: key is String ? key : '',
      date: date,
      counterparty: _text(json, 'counterparty'),
      docKind: _text(json, 'doc_kind'),
      amountKopecks: _int(json, 'amount_kopecks'),
    );
  }

  final String key;
  final CalendarDate date;
  final String counterparty;
  final String docKind;
  final int amountKopecks;

  @override
  List<Object?> get props => [key, date, counterparty, docKind, amountKopecks];
}

/// Ответ `GET /v1/reports/expenses/category`.
class ExpenseCategoryDetail extends Equatable {
  const ExpenseCategoryDetail({
    required this.name,
    required this.periodLabel,
    required this.totalKopecks,
    required this.comparison,
    required this.months,
    required this.suppliers,
    required this.payments,
    required this.paymentCount,
    required this.truncated,
    required this.note,
    required this.summaryText,
  });

  factory ExpenseCategoryDetail.fromJson(Map<String, dynamic> json) {
    final comparison = json['comparison'];
    return ExpenseCategoryDetail(
      name: _text(json, 'name'),
      periodLabel: _text(json, 'period_label'),
      totalKopecks: _int(json, 'total_kopecks'),
      comparison: comparison == null
          ? null
          : ExpensesComparison.fromJson(_map(comparison)),
      months: [
        for (final m in _list(json, 'months')) CategoryMonth.fromJson(m),
      ],
      suppliers: [
        for (final s in _list(json, 'suppliers')) SupplierRow.fromJson(s),
      ],
      payments: [
        for (final p in _list(json, 'payments')) PaymentRow.fromJson(p),
      ],
      paymentCount: _int(json, 'payment_count'),
      truncated: _bool(json, 'truncated'),
      note: _text(json, 'note'),
      summaryText: _text(json, 'summary_text'),
    );
  }

  final String name;
  final String periodLabel;
  final int totalKopecks;
  final ExpensesComparison? comparison;
  final List<CategoryMonth> months;
  final List<SupplierRow> suppliers;
  final List<PaymentRow> payments;
  final int paymentCount;
  final bool truncated;
  final String note;
  final String summaryText;

  @override
  List<Object?> get props => [
    name,
    periodLabel,
    totalKopecks,
    comparison,
    months,
    suppliers,
    payments,
    paymentCount,
    truncated,
    note,
    summaryText,
  ];
}

/// Ответ `GET /v1/reports/expenses/review`: страница платежей без категории и статьи для выбора.
class ExpenseReview extends Equatable {
  const ExpenseReview({
    required this.totalCount,
    required this.totalKopecks,
    required this.items,
    required this.categories,
  });

  factory ExpenseReview.fromJson(Map<String, dynamic> json) {
    final cats = json['categories'];
    if (cats is! List || cats.any((c) => c is! String)) {
      throw const ApiBadResponse();
    }
    return ExpenseReview(
      totalCount: _int(json, 'total_count'),
      totalKopecks: _int(json, 'total_kopecks'),
      items: [for (final i in _list(json, 'items')) PaymentRow.fromJson(i)],
      categories: List<String>.unmodifiable(cats.cast<String>()),
    );
  }

  final int totalCount;
  final int totalKopecks;
  final List<PaymentRow> items;
  final List<String> categories;

  @override
  List<Object?> get props => [totalCount, totalKopecks, items, categories];
}
