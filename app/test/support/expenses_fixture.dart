import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/expenses/data/expenses_api.dart';
import 'package:app/features/expenses/data/expenses_models.dart';
import 'package:mocktail/mocktail.dart';

class MockExpensesApi extends Mock implements ExpensesApi {}

// Выдуманные расходы: два поставщика и статьи; поставщики псевдонимами, ключи платежей условные.

const Map<String, Object?> comparisonJson = {
  'label': 'Август 2026',
  'total_kopecks': 98000000,
  'change_kopecks': -8000000,
  'change_bps': -816,
  'phrase': 'На 8% меньше, чем за такой же срок августа',
};

Map<String, Object?> categoryRowJson(
  String name,
  int rank,
  int amount,
  int share, {
  bool review = false,
  String direction = 'up',
  int? change = 1000000,
  int? changeBps = 1250,
}) => {
  'name': name,
  'color_rank': rank,
  'needs_review': review,
  'amount_kopecks': amount,
  'share_bps': share,
  'change_kopecks': change,
  'change_bps': changeBps,
  'direction': direction,
};

Map<String, Object?> overviewJson({
  bool withPlaque = true,
  bool withOther = true,
  Object? comparison = comparisonJson,
}) => {
  'as_of': '2026-09-15',
  'range': 'month',
  'period': {
    'key': '2026-09',
    'from': '2026-09-01',
    'to': '2026-09-15',
    'partial': true,
  },
  'period_label': 'Сентябрь 2026',
  'period_line': 'С 1 по 15 сентября 2026',
  'total_kopecks': 90000000,
  'comparison': comparison,
  'categories': [
    categoryRowJson('Аренда', 0, 45000000, 5000),
    categoryRowJson(
      'Закупки',
      1,
      27000000,
      3000,
      direction: 'down',
      change: -2000000,
      changeBps: -690,
    ),
    categoryRowJson(
      'Реклама',
      2,
      9000000,
      1000,
      direction: 'new',
      change: 9000000,
      changeBps: null,
    ),
    if (withPlaque)
      categoryRowJson(
        'Требует проверки',
        3,
        5000000,
        556,
        review: true,
        direction: 'flat',
        change: 0,
        changeBps: 0,
      ),
  ],
  'other': withOther
      ? {'count': 3, 'amount_kopecks': 4000000, 'share_bps': 444}
      : null,
  'uncategorized': withPlaque
      ? {'share_bps': 556, 'total_kopecks': 5000000}
      : null,
  'summary_text': 'Расходы, сентябрь 2026: 900 000 ₽.',
  'speech_text': 'Расходы, сентябрь 2026: 900 000 ₽. По статьям: Аренда: 450 000 ₽, 50%; Закупки: 270 000 ₽, 30%.',
};

Map<String, Object?> categoryJson({bool payments = false}) => {
  'name': 'Аренда',
  'period_label': 'Сентябрь 2026',
  'total_kopecks': 45000000,
  'comparison': comparisonJson,
  'months': [
    for (var i = 0; i < 12; i++)
      {
        'key':
            '${i < 4 ? 2025 : 2026}-${((i + 9) % 12 + 1).toString().padLeft(2, '0')}',
        'label': 'М${i + 1}',
        'amount_kopecks': 1000000 * (i + 1),
        'selected': i == 11,
        'partial': i == 11,
      },
  ],
  'suppliers': payments
      ? <Object>[]
      : [
          {
            'counterparty': 'Поставщик 001',
            'amount_kopecks': 30000000,
            'share_bps': 6667,
          },
          {
            'counterparty': 'Без поставщика',
            'amount_kopecks': 15000000,
            'share_bps': 3333,
          },
        ],
  'payments': payments
      ? [
          {
            'key': 'k1',
            'date': '2026-09-12',
            'counterparty': 'Поставщик 001',
            'doc_kind': 'Списание с расчетного счета',
            'amount_kopecks': 30000000,
          },
          {
            'key': 'k2',
            'date': '2026-09-03',
            'counterparty': 'Без поставщика',
            'doc_kind': 'Документ',
            'amount_kopecks': 15000000,
          },
        ]
      : <Object>[],
  'payment_count': 2,
  'truncated': false,
  'note': 'Расходы считаются по дате оплаты (кассовый метод).',
  'summary_text': 'Аренда, сентябрь 2026: 450 000 ₽.',
};

Map<String, Object?> reviewJson({int count = 2}) => {
  'as_of': '2026-09-15',
  'total_count': count,
  'total_kopecks': 5000000,
  'offset': 0,
  'items': [
    for (var i = 0; i < count; i++)
      {
        'key': 'u$i',
        'date': '2026-09-0${i + 1}',
        'counterparty': i == 0 ? 'Поставщик 003' : 'Без поставщика',
        'doc_kind': 'Списание с расчетного счета',
        'amount_kopecks': 2500000,
      },
  ],
  'categories': ['Аренда', 'Закупки', 'Реклама'],
};

ExpensesOverview sampleOverview({bool withPlaque = true}) =>
    ExpensesOverview.fromJson(overviewJson(withPlaque: withPlaque));

ExpenseCategoryDetail sampleCategory({bool payments = false}) =>
    ExpenseCategoryDetail.fromJson(categoryJson(payments: payments));

ExpenseReview sampleReview({int count = 2}) =>
    ExpenseReview.fromJson(reviewJson(count: count));

final CalendarDate expensesAsOf = CalendarDate(2026, 9, 15);

/// Фальшивый `ExpensesApi`: по умолчанию отвечает образцами.
class ExpensesFixture {
  ExpensesFixture() {
    registerFallbackValue(ExpensesRange.month);
    registerFallbackValue(ExpensesBreakdown.suppliers);
    when(() => api.overview(any(), period: any(named: 'period')))
        .thenAnswer((_) async => sampleOverview());
    when(
      () => api.category(
        any(),
        range: any(named: 'range'),
        period: any(named: 'period'),
        by: any(named: 'by'),
      ),
    ).thenAnswer(
      (i) async => sampleCategory(
        payments: i.namedArguments[#by] == ExpensesBreakdown.payments,
      ),
    );
    when(() => api.review(offset: any(named: 'offset')))
        .thenAnswer((_) async => sampleReview());
    when(() => api.assign(any(), any(), remember: any(named: 'remember')))
        .thenAnswer((_) async {});
  }

  final MockExpensesApi api = MockExpensesApi();

  void overviewThrows(Object error) =>
      when(() => api.overview(any(), period: any(named: 'period')))
          .thenAnswer((_) async => throw error);

  void overviewReturns(ExpensesOverview value) =>
      when(() => api.overview(any(), period: any(named: 'period')))
          .thenAnswer((_) async => value);

  void categoryThrows(Object error) => when(
    () => api.category(
      any(),
      range: any(named: 'range'),
      period: any(named: 'period'),
      by: any(named: 'by'),
    ),
  ).thenAnswer((_) async => throw error);

  void reviewThrows(Object error) =>
      when(() => api.review(offset: any(named: 'offset')))
          .thenAnswer((_) async => throw error);

  void reviewReturns(ExpenseReview value) =>
      when(() => api.review(offset: any(named: 'offset')))
          .thenAnswer((_) async => value);

  void assignThrows(Object error) =>
      when(() => api.assign(any(), any(), remember: any(named: 'remember')))
          .thenAnswer((_) async => throw error);
}
