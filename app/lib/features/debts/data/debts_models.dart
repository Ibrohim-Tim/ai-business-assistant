import 'package:equatable/equatable.dart';

import '../../../core/format/calendar_date.dart';
import '../../../core/network/api_error.dart';

/// Сторона долгов: «Мне должны» (покупатели) и «Я должен» (поставщики).
enum DebtSide {
  customers('customers'),
  suppliers('suppliers');

  const DebtSide(this.code);

  final String code;

  static DebtSide? fromCode(Object? code) {
    for (final v in values) {
      if (v.code == code) return v;
    }
    return null;
  }
}

/// Сортировка списка контрагентов (значение сервера `sort`).
enum DebtSort {
  amount('amount'),
  age('age'),
  name('name');

  const DebtSort(this.code);

  final String code;
}

/// Фильтр списка (значение сервера `filter`).
enum DebtFilter {
  all('all'),
  overdue('overdue'),
  over30('over30'),
  large('large');

  const DebtFilter(this.code);

  final String code;

  static DebtFilter fromCode(Object? code) =>
      values.firstWhere((v) => v.code == code, orElse: () => DebtFilter.all);
}

/// Возрастные корзины сервера; незнакомый ключ клиент переживает (подпись «Другое»).
const List<String> debtBucketKeys = [
  '0_30',
  '31_60',
  '61_90',
  '91_180',
  '181_365',
  '365_plus',
  'no_date',
];

/// Откуда взят срок оплаты контрагента.
enum TermSource { counterparty, client, contract }

TermSource _source(Object? v) => switch (v) {
  'counterparty' => TermSource.counterparty,
  'contract' => TermSource.contract,
  _ => TermSource.client,
};

Never _bad() => throw const ApiBadResponse();

int _int(Map<String, dynamic> m, String key) {
  final v = m[key];
  if (v is int) return v;
  _bad();
}

int? _intOrNull(Map<String, dynamic> m, String key) {
  final v = m[key];
  if (v == null) return null;
  if (v is int) return v;
  _bad();
}

String _string(Map<String, dynamic> m, String key) {
  final v = m[key];
  if (v is String) return v;
  _bad();
}

Map<String, dynamic> _map(Object? v) => v is Map<String, dynamic> ? v : _bad();

List<Object?> _list(Object? v) => v is List ? v : _bad();

CalendarDate? _dateOrNull(Object? v) {
  if (v == null) return null;
  if (v is! String) _bad();
  return CalendarDate.tryParse(v) ?? _bad();
}

class DebtBucket extends Equatable {
  const DebtBucket({
    required this.key,
    required this.amountKopecks,
    required this.count,
    required this.shareBps,
  });

  final String key;
  final int amountKopecks;
  final int count;
  final int shareBps;

  factory DebtBucket.fromJson(Object? raw) {
    final m = _map(raw);
    return DebtBucket(
      key: _string(m, 'key'),
      amountKopecks: _int(m, 'amount_kopecks'),
      count: _int(m, 'count'),
      shareBps: _int(m, 'share_bps'),
    );
  }

  @override
  List<Object?> get props => [key, amountKopecks, count, shareBps];
}

class DebtItem extends Equatable {
  const DebtItem({
    required this.counterparty,
    required this.amountKopecks,
    required this.overdue,
    required this.daysOverdue,
    required this.oldestAgeDays,
    required this.oldestAmountKopecks,
    required this.termDays,
    required this.termSource,
  });

  final String counterparty;
  final int amountKopecks;
  final bool overdue;
  final int daysOverdue;
  final int? oldestAgeDays;
  final int oldestAmountKopecks;

  /// `null` у долга со сроком из данных.
  final int? termDays;
  final TermSource termSource;

  factory DebtItem.fromJson(Object? raw) {
    final m = _map(raw);
    final overdue = m['overdue'];
    if (overdue is! bool) _bad();
    return DebtItem(
      counterparty: _string(m, 'counterparty'),
      amountKopecks: _int(m, 'amount_kopecks'),
      overdue: overdue,
      daysOverdue: _int(m, 'days_overdue'),
      oldestAgeDays: _intOrNull(m, 'oldest_age_days'),
      oldestAmountKopecks: _int(m, 'oldest_amount_kopecks'),
      termDays: _intOrNull(m, 'term_days'),
      termSource: _source(m['term_source']),
    );
  }

  @override
  List<Object?> get props => [
    counterparty,
    amountKopecks,
    overdue,
    daysOverdue,
    oldestAgeDays,
    oldestAmountKopecks,
    termDays,
    termSource,
  ];
}

/// Ответ `GET /v1/debts`.
class DebtsOverview extends Equatable {
  const DebtsOverview({
    required this.asOf,
    required this.side,
    required this.totalKopecks,
    required this.counterpartyCount,
    required this.overdueKopecks,
    required this.overdueCount,
    required this.buckets,
    required this.items,
    required this.moreCount,
    required this.matchedCount,
    required this.assumedCount,
    required this.assumedTermDays,
    required this.advancesKopecks,
    required this.advancesCount,
    required this.termDays,
  });

  final CalendarDate? asOf;
  final DebtSide side;
  final int totalKopecks;
  final int counterpartyCount;
  final int overdueKopecks;
  final int overdueCount;
  final List<DebtBucket> buckets;
  final List<DebtItem> items;
  final int moreCount;
  final int matchedCount;

  /// Сколько контрагентов считаются по сроку клиента и какой это срок; 0, если таких нет.
  final int assumedCount;
  final int assumedTermDays;
  final int advancesKopecks;
  final int advancesCount;

  /// Срок клиента по умолчанию для этой стороны.
  final int termDays;

  bool get isEmpty => counterpartyCount == 0;

  factory DebtsOverview.fromJson(Map<String, dynamic> json) {
    final side = DebtSide.fromCode(
      json['side'] == 'customer'
          ? 'customers'
          : (json['side'] == 'supplier' ? 'suppliers' : json['side']),
    );
    if (side == null) _bad();
    final assumed = json['assumed'];
    final advances = json['advances'];
    return DebtsOverview(
      asOf: _dateOrNull(json['as_of']),
      side: side,
      totalKopecks: _int(json, 'total_kopecks'),
      counterpartyCount: _int(json, 'counterparty_count'),
      overdueKopecks: _int(json, 'overdue_kopecks'),
      overdueCount: _int(json, 'overdue_count'),
      buckets: List.unmodifiable([
        for (final b in _list(json['buckets'])) DebtBucket.fromJson(b),
      ]),
      items: List.unmodifiable([
        for (final i in _list(json['items'])) DebtItem.fromJson(i),
      ]),
      moreCount: _int(json, 'more_count'),
      matchedCount: _int(json, 'matched_count'),
      assumedCount: assumed == null ? 0 : _int(_map(assumed), 'count'),
      assumedTermDays: assumed == null ? 0 : _int(_map(assumed), 'term_days'),
      advancesKopecks: advances == null
          ? 0
          : _int(_map(advances), 'amount_kopecks'),
      advancesCount: advances == null ? 0 : _int(_map(advances), 'count'),
      termDays: _int(json, 'term_days'),
    );
  }

  /// Тот же ответ с добавленной следующей страницей списка (итоги берутся из новой).
  DebtsOverview withMore(DebtsOverview next) => DebtsOverview(
    asOf: next.asOf,
    side: next.side,
    totalKopecks: next.totalKopecks,
    counterpartyCount: next.counterpartyCount,
    overdueKopecks: next.overdueKopecks,
    overdueCount: next.overdueCount,
    buckets: next.buckets,
    items: List.unmodifiable([...items, ...next.items]),
    moreCount: next.moreCount,
    matchedCount: next.matchedCount,
    assumedCount: next.assumedCount,
    assumedTermDays: next.assumedTermDays,
    advancesKopecks: next.advancesKopecks,
    advancesCount: next.advancesCount,
    termDays: next.termDays,
  );

  @override
  List<Object?> get props => [
    asOf,
    side,
    totalKopecks,
    counterpartyCount,
    overdueKopecks,
    overdueCount,
    buckets,
    items,
    moreCount,
    matchedCount,
    assumedCount,
    assumedTermDays,
    advancesKopecks,
    advancesCount,
    termDays,
  ];
}

class DebtDocument extends Equatable {
  const DebtDocument({
    required this.documentDate,
    required this.amountKopecks,
    required this.dueDate,
    required this.daysOverdue,
    required this.ageDays,
    required this.ageAssumed,
  });

  final CalendarDate? documentDate;
  final int amountKopecks;
  final CalendarDate? dueDate;
  final int daysOverdue;
  final int? ageDays;
  final bool ageAssumed;

  factory DebtDocument.fromJson(Object? raw) {
    final m = _map(raw);
    return DebtDocument(
      documentDate: _dateOrNull(m['document_date']),
      amountKopecks: _int(m, 'amount_kopecks'),
      dueDate: _dateOrNull(m['due_date']),
      daysOverdue: _int(m, 'days_overdue'),
      ageDays: _intOrNull(m, 'age_days'),
      ageAssumed: m['age_assumed'] == true,
    );
  }

  @override
  List<Object?> get props => [
    documentDate,
    amountKopecks,
    dueDate,
    daysOverdue,
    ageDays,
    ageAssumed,
  ];
}

class DebtMonth extends Equatable {
  const DebtMonth({required this.month, required this.amountKopecks});

  final CalendarDate month;
  final int amountKopecks;

  factory DebtMonth.fromJson(Object? raw) {
    final m = _map(raw);
    final month = _dateOrNull(m['month']);
    if (month == null) _bad();
    return DebtMonth(month: month, amountKopecks: _int(m, 'amount_kopecks'));
  }

  @override
  List<Object?> get props => [month, amountKopecks];
}

/// Ответ `GET /v1/debts/counterparty` (и `PUT`, `DELETE` срока).
class DebtCard extends Equatable {
  const DebtCard({
    required this.asOf,
    required this.side,
    required this.counterparty,
    required this.amountKopecks,
    required this.daysOverdue,
    required this.termDays,
    required this.termSource,
    required this.clientTermDays,
    required this.documents,
    required this.history,
  });

  final CalendarDate? asOf;
  final DebtSide side;
  final String counterparty;
  final int amountKopecks;
  final int daysOverdue;
  final int? termDays;
  final TermSource termSource;
  final int clientTermDays;
  final List<DebtDocument> documents;
  final List<DebtMonth> history;

  factory DebtCard.fromJson(Map<String, dynamic> json) {
    final raw = json['side'];
    final side = DebtSide.fromCode(
      raw == 'customer' ? 'customers' : (raw == 'supplier' ? 'suppliers' : raw),
    );
    if (side == null) _bad();
    return DebtCard(
      asOf: _dateOrNull(json['as_of']),
      side: side,
      counterparty: _string(json, 'counterparty'),
      amountKopecks: _int(json, 'amount_kopecks'),
      daysOverdue: _int(json, 'days_overdue'),
      termDays: _intOrNull(json, 'term_days'),
      termSource: _source(json['term_source']),
      clientTermDays: _int(json, 'client_term_days'),
      documents: List.unmodifiable([
        for (final d in _list(json['documents'])) DebtDocument.fromJson(d),
      ]),
      history: List.unmodifiable([
        for (final h in _list(json['history'])) DebtMonth.fromJson(h),
      ]),
    );
  }

  @override
  List<Object?> get props => [
    asOf,
    side,
    counterparty,
    amountKopecks,
    daysOverdue,
    termDays,
    termSource,
    clientTermDays,
    documents,
    history,
  ];
}
