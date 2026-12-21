import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/charts/data/charts_api.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:mocktail/mocktail.dart';

class MockChartsApi extends Mock implements ChartsApi {}

final CalendarDate chartsAsOf = CalendarDate(2026, 9, 29);

ChartPeriod samplePeriod({bool partial = true}) => ChartPeriod(
  key: '2026-09',
  from: CalendarDate(2026, 9, 1),
  to: partial ? chartsAsOf : CalendarDate(2026, 9, 30),
  partial: partial,
);

const List<String> _labels = ['Апр', 'Май', 'Июн', 'Июл', 'Авг', 'Сен'];
const List<String> _keys = [
  '2026-04',
  '2026-05',
  '2026-06',
  '2026-07',
  '2026-08',
  '2026-09',
];

/// Остаток по месяцам, как в макете (выдуманные числа): снижается с 2,4 млн до 1,5 млн, последний месяц неполный.
BalanceChart sampleBalance({
  List<int?>? values,
  bool partialLast = true,
  int? balance = 152948200,
  String? withdrawalsNote,
  MoneyBreakdown? breakdown,
}) {
  final v =
      values ??
      [240000000, 210000000, 190000000, 170000000, 150000000, 152948200];
  return BalanceChart(
    asOf: chartsAsOf,
    period: samplePeriod(partial: partialLast),
    balanceKopecks: balance,
    dataFrom: CalendarDate(2024, 12, 1),
    points: [
      for (var i = 0; i < v.length; i++)
        BalancePoint(
          key: _keys[i],
          label: _labels[i],
          partial: partialLast && i == v.length - 1,
          date: v[i] == null
              ? null
              : CalendarDate(2026, 4 + i, i == v.length - 1 ? 29 : 28),
          valueKopecks: v[i],
        ),
    ],
    withdrawalsNote: withdrawalsNote,
    breakdown: breakdown,
    summaryText: 'Остаток на 29\u00A0сентября 2026\u00A0года: 1 529 482 ₽.',
    speechText: 'Деньги на счёте. Остаток на конец месяца: апрель 2026 — 2 400 000 ₽; сентябрь 2026, на 29 сентября — 1 529 482 ₽.',
  );
}

CashflowChart sampleCashflow({bool partialLast = true, bool empty = false}) {
  final income = [
    250000000,
    250400000,
    249700000,
    250300000,
    249800000,
    250000000,
  ];
  final expense = [
    210000000,
    211000000,
    212000000,
    213000000,
    215895200,
    224158600,
  ];
  return CashflowChart(
    asOf: chartsAsOf,
    period: samplePeriod(partial: partialLast),
    dataFrom: CalendarDate(2024, 12, 1),
    points: [
      for (var i = 0; i < 6; i++)
        CashflowPoint(
          key: _keys[i],
          label: _labels[i],
          partial: partialLast && i == 5,
          incomeKopecks: empty ? null : income[i],
          expenseKopecks: empty ? null : expense[i],
          profitKopecks: empty ? null : income[i] - expense[i],
        ),
    ],
    summaryText: empty ? 'За эти месяцы данных ещё нет.' : 'С 1 по 29 сентября: доходы 2 500 000 ₽, расходы 2 241 586 ₽, прибыль 258 414 ₽.',
    speechText: 'Доходы, расходы и прибыль по месяцам: апрель 2026 — доходы 2 500 000 ₽, расходы 2 100 000 ₽, прибыль 400 000 ₽.',
  );
}

ExpensesChart sampleExpenses({bool empty = false}) {
  ExpenseItem item(
    String name,
    int amount,
    int prev, {
    bool other = false,
    int count = 1,
  }) => ExpenseItem(
    category: name,
    other: other,
    count: count,
    amountKopecks: amount,
    shareBps: amount * 10000 ~/ 224158600,
    previousAmountKopecks: prev,
    changeKopecks: amount - prev,
    changeBps: prev == 0 ? null : ((amount - prev) * 10000 ~/ prev),
  );
  return ExpensesChart(
    asOf: chartsAsOf,
    period: samplePeriod(),
    dataFrom: CalendarDate(2024, 12, 1),
    totalKopecks: empty ? 0 : 224158600,
    items: empty
        ? const []
        : [
            item('Зарплата', 108000000, 108000000),
            item('Материалы', 52000000, 54000000),
            item('Аренда', 24000000, 18000000),
            item('Транспорт и логистика', 24000000, 22000000),
            item('Налоги и взносы', 12000000, 12000000),
            item('Остальные статьи', 4158600, 4000000, other: true, count: 3),
          ],
    previous: empty
        ? null
        : ExpensesPrevious(
            period: ChartPeriod(
              key: '2026-08',
              from: CalendarDate(2026, 8, 1),
              to: CalendarDate(2026, 8, 29),
              partial: true,
            ),
            totalKopecks: 200000000,
            changeKopecks: 24158600,
            changeBps: 1208,
          ),
    summaryText: empty ? 'С 1 по 29 сентября расходов не было.' : 'С 1 по 29 сентября расходы: 2 241 586 ₽. Больше всего — «Зарплата»: 1 080 000 ₽, 48%.',
    speechText: 'Расходы по статьям. С 1 по 29 сентября всего 2 241 586 ₽.',
  );
}

/// Расходы за август целиком (ответ на `period=last_month`).
ExpensesChart sampleExpensesLastMonth() => ExpensesChart(
  asOf: chartsAsOf,
  period: ChartPeriod(
    key: '2026-08',
    from: CalendarDate(2026, 8, 1),
    to: CalendarDate(2026, 8, 31),
    partial: false,
  ),
  dataFrom: CalendarDate(2024, 12, 1),
  totalKopecks: 230000000,
  items: const [
    ExpenseItem(
      category: 'Зарплата',
      other: false,
      count: 1,
      amountKopecks: 108000000,
      shareBps: 4696,
      previousAmountKopecks: 100000000,
      changeKopecks: 8000000,
      changeBps: 800,
    ),
    ExpenseItem(
      category: 'Материалы',
      other: false,
      count: 1,
      amountKopecks: 122000000,
      shareBps: 5304,
      previousAmountKopecks: 0,
      changeKopecks: 122000000,
      changeBps: null,
    ),
  ],
  previous: ExpensesPrevious(
    period: ChartPeriod(
      key: '2026-07',
      from: CalendarDate(2026, 7, 1),
      to: CalendarDate(2026, 7, 31),
      partial: false,
    ),
    totalKopecks: 200000000,
    changeKopecks: 30000000,
    changeBps: 1500,
  ),
  summaryText: 'В августе расходы: 2 300 000 ₽.',
  speechText: 'Расходы по статьям. В августе всего 2 300 000 ₽.',
);

AgingChart sampleAging({bool empty = false}) => AgingChart(
  asOf: chartsAsOf,
  totalKopecks: empty ? 0 : 180000000,
  buckets: [
    AgingBucket(
      key: 'current',
      amountKopecks: empty ? 0 : 88000000,
      count: empty ? 0 : 2,
    ),
    AgingBucket(
      key: 'overdue_1_30',
      amountKopecks: empty ? 0 : 18500000,
      count: empty ? 0 : 1,
    ),
    AgingBucket(
      key: 'overdue_31_60',
      amountKopecks: empty ? 0 : 9500000,
      count: empty ? 0 : 1,
    ),
    AgingBucket(
      key: 'overdue_60_plus',
      amountKopecks: empty ? 0 : 64000000,
      count: empty ? 0 : 1,
    ),
    const AgingBucket(key: 'no_due_date', amountKopecks: 0, count: 0),
    const AgingBucket(key: 'unknown', amountKopecks: 0, count: 0),
  ],
  overdueKopecks: empty ? 0 : 92000000,
  summaryText: empty
      ? 'Долгов клиентов перед вами нет.'
      : 'Вам должны 1 800 000 ₽, из них просрочено 920 000 ₽.',
  speechText: 'Кто должен. Вам должны всего 1 800 000 ₽.',
);

/// Список должников корзины, согласованный с [sampleAging]: сумма и число долгов корзины те же (выдуманные имена и числа).
DebtorsChart sampleDebtors(String bucket, {bool empty = false}) {
  const rows = <String, List<(String, int, String?, int?)>>{
    'current': [
      ('ООО «Меридиан»', 46000000, '2026-10-10', 0),
      ('АО «Ремстрой-Юг»', 42000000, '2026-10-20', 0),
    ],
    'overdue_1_30': [('ООО «Домовой»', 18500000, '2026-09-22', 7)],
    'overdue_31_60': [('ИП Крылов А.В.', 9500000, '2026-08-25', 35)],
    'overdue_60_plus': [('ООО «СтройАльянс»', 64000000, '2026-07-29', 62)],
  };
  final list = empty
      ? const <(String, int, String?, int?)>[]
      : rows[bucket] ?? const [];
  final total = list.fold<int>(0, (sum, r) => sum + r.$2);
  return DebtorsChart(
    asOf: chartsAsOf,
    bucket: bucket,
    totalKopecks: total,
    debtsCount: list.length,
    debtorsCount: list.length,
    items: [
      for (final r in list)
        Debtor(
          name: r.$1,
          amountKopecks: r.$2,
          dueDate: r.$3 == null ? null : CalendarDate.tryParse(r.$3!),
          daysOverdue: r.$4,
        ),
    ],
    more: null,
    summaryText: list.isEmpty
        ? 'Корзина «$bucket»: долгов нет.'
        : 'Корзина «$bucket»: $total коп., должников ${list.length}.',
    speechText: 'Кто должен. Корзина «$bucket», должников ${list.length}.',
  );
}

PaymentsChart samplePayments({bool empty = false, int unknownInWeek3 = 1}) {
  PaymentsWeek week(int i, int amount, int unknown) => PaymentsWeek(
    from: _weekFrom(i),
    to: _weekTo(i),
    days: i == 4 ? 3 : 7,
    amountKopecks: amount,
    unknownAmountCount: unknown,
  );
  return PaymentsChart(
    asOf: chartsAsOf,
    windowFrom: chartsAsOf,
    windowTo: CalendarDate(2026, 10, 29),
    weeks: [
      week(0, empty ? 0 : 38000000, 0),
      week(1, empty ? 0 : 9500000, 0),
      week(2, empty ? 0 : 12000000, 0),
      week(3, empty ? 0 : 21000000, empty ? 0 : unknownInWeek3),
      week(4, empty ? 0 : 34400000, 0),
    ],
    totalKopecks: empty ? 0 : 114900000,
    unknownAmountCount: empty ? 0 : unknownInWeek3,
    overdueKopecks: 0,
    overdueCount: 0,
    undatedKopecks: 0,
    undatedCount: 0,
    summaryText: empty
        ? 'Известных платежей на 30 дней по 29\u00A0октября 2026\u00A0года нет.'
        : 'Известные платежи на 30 дней по 29\u00A0октября 2026\u00A0года: 1 149 000 ₽.',
    speechText: 'Платежи на 30 дней. Известные платежи: 1 149 000 ₽.',
  );
}

CalendarDate _weekFrom(int i) {
  const starts = [(9, 29), (10, 6), (10, 13), (10, 20), (10, 27), (11, 3)];
  return CalendarDate(2026, starts[i].$1, starts[i].$2);
}

CalendarDate _weekTo(int i) {
  const ends = [(10, 5), (10, 12), (10, 19), (10, 26), (10, 29)];
  return CalendarDate(2026, ends[i].$1, ends[i].$2);
}

/// Фальшивый `ChartsApi`: по умолчанию отвечает макетными образцами; месяцы запоминаются, сбои задаются по метрикам.
class ChartsFixture {
  ChartsFixture() {
    registerFallbackValue('');
    returnsBalance(sampleBalance());
    returnsCashflow(sampleCashflow());
    returnsExpenses(sampleExpenses());
    returnsExpensesLastMonth(sampleExpensesLastMonth());
    returnsAging(sampleAging());
    returnsPayments(samplePayments());
    when(() => api.receivablesDebtors(any())).thenAnswer(
      (i) async => sampleDebtors(i.positionalArguments.single as String),
    );
  }

  final MockChartsApi api = MockChartsApi();

  void returnsBalance(BalanceChart v) =>
      when(() => api.balance(months: any(named: 'months')))
          .thenAnswer((_) async => v);
  void returnsCashflow(CashflowChart v) =>
      when(() => api.cashflow(months: any(named: 'months')))
          .thenAnswer((_) async => v);
  void returnsExpenses(ExpensesChart v) =>
      when(api.expensesByCategory).thenAnswer((_) async => v);
  void returnsExpensesLastMonth(ExpensesChart v) =>
      when(api.expensesLastMonth).thenAnswer((_) async => v);
  void expensesLastMonthThrows(Object e) =>
      when(api.expensesLastMonth).thenAnswer((_) async => throw e);
  void returnsAging(AgingChart v) =>
      when(api.receivablesAging).thenAnswer((_) async => v);
  void returnsPayments(PaymentsChart v) =>
      when(api.payments30d).thenAnswer((_) async => v);

  void balanceThrows(Object e) =>
      when(() => api.balance(months: any(named: 'months')))
          .thenAnswer((_) async => throw e);
  void cashflowThrows(Object e) =>
      when(() => api.cashflow(months: any(named: 'months')))
          .thenAnswer((_) async => throw e);
  void expensesThrows(Object e) =>
      when(api.expensesByCategory).thenAnswer((_) async => throw e);
  void agingThrows(Object e) =>
      when(api.receivablesAging).thenAnswer((_) async => throw e);
  void returnsDebtors(String bucket, DebtorsChart v) =>
      when(() => api.receivablesDebtors(bucket)).thenAnswer((_) async => v);
  void debtorsThrow(Object e) =>
      when(() => api.receivablesDebtors(any()))
          .thenAnswer((_) async => throw e);
  void paymentsThrows(Object e) =>
      when(api.payments30d).thenAnswer((_) async => throw e);

  /// Все пять запросов падают одной ошибкой.
  void allThrow(Object e) {
    balanceThrows(e);
    cashflowThrows(e);
    expensesThrows(e);
    agingThrows(e);
    paymentsThrows(e);
  }
}
