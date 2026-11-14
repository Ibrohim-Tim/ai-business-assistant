// Ответы `GET /v1/charts/series` в форме, какую отдаёт бэкенд (`backend/internal/reports/charts.go`, поля и ключи `json:`
// оттуда): значения выдуманные. Нужны тестам разбора, клиента и потока подписки.

Map<String, Object?> periodJson({bool partial = true}) => {
  'key': '2026-09',
  'from': '2026-09-01',
  'to': partial ? '2026-09-29' : '2026-09-30',
  'partial': partial,
};

Map<String, Object?> balancePointJson(
  String key,
  String label,
  int? value, {
  bool partial = false,
  String? date,
}) => {
  'key': key,
  'label': label,
  'partial': partial,
  'kind': 'fact',
  'date': value == null ? null : (date ?? '$key-28'),
  'value_kopecks': value,
};

Map<String, Object?> balanceJson() => {
  'metric': 'balance',
  'as_of': '2026-09-29',
  'period': periodJson(),
  'balance_kopecks': 152948200,
  'data_from': '2024-12-01',
  'points': [
    balancePointJson('2026-07', 'Июл', 162802000, date: '2026-07-31'),
    balancePointJson('2026-08', 'Авг', 162106800, date: '2026-08-31'),
    balancePointJson(
      '2026-09',
      'Сен',
      152948200,
      partial: true,
      date: '2026-09-29',
    ),
  ],
  'summary_text': 'Остаток на 29\u00A0сентября 2026\u00A0года: 1 529 482 ₽.',
  'speech_text':
      'Деньги на счёте. Остаток на конец месяца: июль 2026 — 1 628 020 ₽.',
};

Map<String, Object?> cashflowPointJson(
  String key,
  String label,
  int? income,
  int? expense, {
  bool partial = false,
}) => {
  'key': key,
  'label': label,
  'partial': partial,
  'kind': 'fact',
  'income_kopecks': income,
  'expense_kopecks': expense,
  'profit_kopecks': income == null ? null : income - expense!,
};

Map<String, Object?> cashflowJson() => {
  'metric': 'cashflow',
  'as_of': '2026-09-29',
  'period': periodJson(),
  'data_from': '2024-12-01',
  'points': [
    cashflowPointJson('2026-07', 'Июл', 249800000, 213665200),
    cashflowPointJson('2026-08', 'Авг', 250200000, 215895200),
    cashflowPointJson('2026-09', 'Сен', 250000000, 224158600, partial: true),
  ],
  'summary_text': 'С 1 по 29 сентября: доходы 2 500 000 ₽.',
  'speech_text':
      'Доходы, расходы и прибыль по месяцам: июль 2026 — доходы 2 498 000 ₽.',
};

Map<String, Object?> expensesJson() => {
  'metric': 'expenses_by_category',
  'as_of': '2026-09-29',
  'period': periodJson(),
  'data_from': '2024-12-01',
  'total_kopecks': 224158600,
  'previous': {
    'period': {
      'key': '2026-08',
      'from': '2026-08-01',
      'to': '2026-08-29',
      'partial': true,
    },
    'total_kopecks': 200000000,
    'change_kopecks': 24158600,
    'change_bps': 1208,
  },
  'items': [
    {
      'category': 'Зарплата',
      'other': false,
      'count': 1,
      'amount_kopecks': 108000000,
      'share_bps': 4818,
      'previous_amount_kopecks': 108000000,
      'change_kopecks': 0,
      'change_bps': 0,
    },
    {
      'category': 'Остальные статьи',
      'other': true,
      'count': 2,
      'amount_kopecks': 116158600,
      'share_bps': 5182,
      'previous_amount_kopecks': 0,
      'change_kopecks': 116158600,
      'change_bps': null,
    },
  ],
  'summary_text': 'С 1 по 29 сентября расходы: 2 241 586 ₽.',
  'speech_text': 'Расходы по статьям. С 1 по 29 сентября всего 2 241 586 ₽.',
};

Map<String, Object?> agingJson() => {
  'metric': 'receivables_aging',
  'as_of': '2026-09-29',
  'total_kopecks': 180000000,
  'buckets': [
    {'key': 'current', 'amount_kopecks': 88000000, 'count': 2},
    {'key': 'overdue_1_30', 'amount_kopecks': 18500000, 'count': 1},
    {'key': 'overdue_31_60', 'amount_kopecks': 9500000, 'count': 1},
    {'key': 'overdue_60_plus', 'amount_kopecks': 64000000, 'count': 1},
    {'key': 'no_due_date', 'amount_kopecks': 0, 'count': 0},
    {'key': 'unknown', 'amount_kopecks': 0, 'count': 0},
  ],
  'overdue_kopecks': 92000000,
  'overdue_30_kopecks': 73500000,
  'overdue_60_kopecks': 64000000,
  'summary_text': 'Вам должны 1 800 000 ₽, из них просрочено 920 000 ₽.',
  'speech_text': 'Кто должен. Вам должны всего 1 800 000 ₽.',
};

Map<String, Object?> weekJson(
  String from,
  String to,
  int days,
  int amount,
  int unknown,
) => {
  'from': from,
  'to': to,
  'days': days,
  'amount_kopecks': amount,
  'unknown_amount_count': unknown,
};

Map<String, Object?> paymentsJson() => {
  'metric': 'payments_30d',
  'as_of': '2026-09-29',
  'window_from': '2026-09-29',
  'window_to': '2026-10-29',
  'weeks': [
    weekJson('2026-09-29', '2026-10-05', 7, 38000000, 0),
    weekJson('2026-10-06', '2026-10-12', 7, 9500000, 0),
    weekJson('2026-10-13', '2026-10-19', 7, 12000000, 0),
    weekJson('2026-10-20', '2026-10-26', 7, 21000000, 1),
    weekJson('2026-10-27', '2026-10-29', 3, 34400000, 0),
  ],
  'total_kopecks': 114900000,
  'unknown_amount_count': 1,
  'overdue_kopecks': 0,
  'overdue_count': 0,
  'undated_kopecks': 0,
  'undated_count': 0,
  'summary_text': 'Известные платежи на 30 дней по 29\u00A0октября 2026\u00A0года: 1 149 000 ₽.',
  'speech_text': 'Платежи на 30 дней. Известные платежи: 1 149 000 ₽.',
};

/// Ответ без данных (у клиента нет снимков остатка): как отдаёт сервер, `null` вместо сумм и пустые списки.
Map<String, Object?> noDataBalanceJson() => {
  'metric': 'balance',
  'as_of': null,
  'period': null,
  'balance_kopecks': null,
  'data_from': null,
  'points': <Object>[],
  'summary_text': 'Данных ещё нет, синхронизация не прошла.',
  'speech_text': 'Данных ещё нет, синхронизация не прошла.',
};

/// Ответ нужной метрики (для сервера теста).
/// Ответ `receivables_debtors` для корзины: согласован с [agingJson] (те же итог и число долгов), имена выдуманные.
Map<String, Object?> debtorsJson(String bucket) {
  const rows = <String, List<(String, int, String?, int?)>>{
    'current': [
      ('ООО «Меридиан»', 46000000, '2026-10-10', 0),
      ('АО «Ремстрой-Юг»', 42000000, '2026-10-20', 0),
    ],
    'overdue_1_30': [('ООО «Домовой»', 18500000, '2026-09-22', 7)],
    'overdue_31_60': [('ИП Крылов А.В.', 9500000, '2026-08-25', 35)],
    'overdue_60_plus': [('ООО «СтройАльянс»', 64000000, '2026-07-29', 62)],
  };
  final list = rows[bucket] ?? const <(String, int, String?, int?)>[];
  final total = list.fold<int>(0, (sum, r) => sum + r.$2);
  return {
    'metric': 'receivables_debtors',
    'as_of': '2026-09-29',
    'bucket': bucket,
    'total_kopecks': total,
    'debts_count': list.length,
    'debtors_count': list.length,
    'items': [
      for (final r in list)
        {
          'name': r.$1,
          'amount_kopecks': r.$2,
          'due_date': r.$3,
          'days_overdue': r.$4,
        },
    ],
    'more': null,
    'summary_text': list.isEmpty
        ? 'Корзина: долгов нет.'
        : 'Корзина: ${list.length} должн.',
    'speech_text': 'Кто должен. Корзина.',
  };
}

Map<String, Object?> chartJsonFor(String metric) => switch (metric) {
  'balance' => balanceJson(),
  'cashflow' => cashflowJson(),
  'expenses_by_category' => expensesJson(),
  'receivables_aging' => agingJson(),
  'payments_30d' => paymentsJson(),
  _ => throw ArgumentError(metric),
};

const List<String> chartMetrics = [
  'balance',
  'cashflow',
  'expenses_by_category',
  'receivables_aging',
  'payments_30d',
];
