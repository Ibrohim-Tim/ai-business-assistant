import 'package:app/features/debts/data/debts_api.dart';
import 'package:app/features/debts/data/debts_models.dart';
import 'package:mocktail/mocktail.dart';

class MockDebtsApi extends Mock implements DebtsApi {}

// Выдуманные долги: у покупателей четыре контрагента, у поставщиков два и аванс. Суммы в копейках.

Map<String, Object?> itemJson(
  String name,
  int amount, {
  bool overdue = false,
  int daysOverdue = 0,
  int? age = 20,
  int oldest = 0,
  int? term = 14,
  String source = 'client',
}) => {
  'counterparty': name,
  'amount_kopecks': amount,
  'overdue': overdue,
  'days_overdue': daysOverdue,
  'oldest_age_days': age,
  'oldest_amount_kopecks': oldest == 0 ? amount : oldest,
  'term_days': term,
  'term_source': source,
  'bucket_kopecks': null,
};

Map<String, Object?> bucketJson(String key, int amount, int count, int share) =>
    {'key': key, 'amount_kopecks': amount, 'count': count, 'share_bps': share};

Map<String, Object?> overviewJson({
  String side = 'customer',
  List<Map<String, Object?>>? items,
  int total = 100000000,
  int count = 4,
  int overdue = 40000000,
  int overdueCount = 2,
  int more = 0,
  int matched = 4,
  bool assumed = true,
  Object? advances,
  Object? asOf = '2026-09-29',
  List<Map<String, Object?>>? buckets,
}) => {
  'as_of': asOf,
  'side': side,
  'total_kopecks': total,
  'counterparty_count': count,
  'overdue_kopecks': overdue,
  'overdue_count': overdueCount,
  'buckets':
      buckets ??
      [
        bucketJson('0_30', 30000000, 1, 3000),
        bucketJson('31_60', 20000000, 1, 2000),
        bucketJson('61_90', 0, 0, 0),
        bucketJson('91_180', 40000000, 1, 4000),
        bucketJson('181_365', 10000000, 1, 1000),
        bucketJson('365_plus', 0, 0, 0),
      ],
  'items':
      items ??
      [
        itemJson(
          'Покупатель 001',
          40000000,
          overdue: true,
          daysOverdue: 76,
          age: 120,
          oldest: 25000000,
        ),
        itemJson('Покупатель 002', 30000000, age: 12),
        itemJson(
          'Покупатель 003',
          20000000,
          overdue: true,
          daysOverdue: 16,
          age: 45,
          term: 30,
          source: 'counterparty',
        ),
        itemJson(
          'Покупатель 004',
          10000000,
          age: 200,
          term: null,
          source: 'contract',
        ),
      ],
  'more_count': more,
  'matched_count': matched,
  'assumed': assumed ? {'count': 3, 'term_days': 14} : null,
  'advances': advances,
  'term_days': 14,
};

Map<String, Object?> cardJson({
  String side = 'customer',
  String name = 'Покупатель 001',
  int amount = 40000000,
  int overdue = 76,
  String source = 'client',
  int? term = 14,
  List<Map<String, Object?>>? documents,
  List<Map<String, Object?>>? history,
}) => {
  'as_of': '2026-09-29',
  'side': side,
  'counterparty': name,
  'amount_kopecks': amount,
  'days_overdue': overdue,
  'term_days': term,
  'term_source': source,
  'client_term_days': 14,
  'documents':
      documents ??
      [
        {
          'document_date': '2026-06-01',
          'amount_kopecks': 25000000,
          'due_date': '2026-06-15',
          'days_overdue': 76,
          'age_days': 90,
          'age_assumed': false,
        },
        {
          'document_date': '2026-09-10',
          'amount_kopecks': 15000000,
          'due_date': '2026-09-24',
          'days_overdue': 5,
          'age_days': 19,
          'age_assumed': false,
        },
      ],
  'history':
      history ??
      [
        {'month': '2026-07-01', 'amount_kopecks': 25000000},
        {'month': '2026-08-01', 'amount_kopecks': 25000000},
        {'month': '2026-09-01', 'amount_kopecks': 40000000},
      ],
};

DebtsOverview overviewOf(Map<String, Object?> json) =>
    DebtsOverview.fromJson(json);

DebtCard cardOf(Map<String, Object?> json) => DebtCard.fromJson(json);

/// Фальшивый `DebtsApi`: по умолчанию отвечает образцами; запросы запоминаются.
class DebtsFixture {
  /// [advances] — у стороны «Я должен» есть переплаты; при включённом скрытии сервер их, как и настоящий, не отдаёт.
  DebtsFixture({bool advances = true}) {
    registerFallbackValue(const DebtQuery(side: DebtSide.customers));
    registerFallbackValue(DebtSide.customers);
    when(
      () => api.overview(
        any(),
        limit: any(named: 'limit'),
        offset: any(named: 'offset'),
      ),
    ).thenAnswer((i) async {
      final q = i.positionalArguments.first as DebtQuery;
      queries.add(q);
      return overviewOf(
        q.side == DebtSide.suppliers
            ? overviewJson(
                side: 'supplier',
                items: [
                  itemJson(
                    'Поставщик 001',
                    70000000,
                    overdue: true,
                    daysOverdue: 30,
                    age: 50,
                  ),
                  itemJson('Поставщик 002', 30000000, age: 10),
                ],
                count: 2,
                matched: 2,
                total: 100000000,
                overdue: 70000000,
                overdueCount: 1,
                advances: advances && !q.hideAdvances
                    ? {'amount_kopecks': 500000, 'count': 1}
                    : null,
              )
            : overviewJson(),
      );
    });
    when(() => api.card(any(), any())).thenAnswer((i) async {
      cards.add(i.positionalArguments[1] as String);
      return cardOf(cardJson(name: i.positionalArguments[1] as String));
    });
    when(() => api.setTerm(any(), any(), any())).thenAnswer((i) async {
      terms.add(i.positionalArguments[2] as int?);
      final days = i.positionalArguments[2] as int;
      return cardOf(
        cardJson(
          name: i.positionalArguments[1] as String,
          source: 'counterparty',
          term: days,
          overdue: 0,
        ),
      );
    });
    when(() => api.clearTerm(any(), any())).thenAnswer((i) async {
      terms.add(null);
      return cardOf(cardJson(name: i.positionalArguments[1] as String));
    });
  }

  final MockDebtsApi api = MockDebtsApi();
  final List<DebtQuery> queries = [];
  final List<String> cards = [];
  final List<int?> terms = [];

  void overviewReturns(Map<String, Object?> json) => when(
    () => api.overview(
      any(),
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
    ),
  ).thenAnswer((_) async => overviewOf(json));

  void overviewThrows(Object error) => when(
    () => api.overview(
      any(),
      limit: any(named: 'limit'),
      offset: any(named: 'offset'),
    ),
  ).thenAnswer((_) async => throw error);

  void cardThrows(Object error) =>
      when(() => api.card(any(), any())).thenAnswer((_) async => throw error);

  void termThrows(Object error) =>
      when(() => api.setTerm(any(), any(), any()))
          .thenAnswer((_) async => throw error);
}
