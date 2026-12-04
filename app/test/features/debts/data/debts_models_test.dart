import 'package:app/core/network/api_error.dart';
import 'package:app/features/debts/data/debts_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/debts_fixture.dart';

// Разбор ответов «Долгов»: ровно контракт сервера, незнакомое переживается, повреждённое — ApiBadResponse.

void main() {
  group('список', () {
    test('обычный ответ', () {
      final o = overviewOf(overviewJson());
      expect(o.side, DebtSide.customers);
      expect(o.totalKopecks, 100000000);
      expect(o.counterpartyCount, 4);
      expect(o.items, hasLength(4));
      expect(o.items[0].overdue, isTrue);
      expect(o.items[0].daysOverdue, 76);
      expect(o.items[0].oldestAmountKopecks, 25000000);
      expect(o.items[2].termSource, TermSource.counterparty);
      expect(o.items[3].termSource, TermSource.contract);
      expect(o.items[3].termDays, isNull);
      expect(o.buckets.map((b) => b.key), debtBucketKeys.take(6));
      expect(o.assumedCount, 3);
      expect(o.assumedTermDays, 14);
      expect(o.advancesCount, 0);
      expect(o.isEmpty, isFalse);
    });

    test('поставщики и переплаты', () {
      final o = overviewOf(
        overviewJson(
          side: 'supplier',
          advances: {'amount_kopecks': 500, 'count': 2},
        ),
      );
      expect(o.side, DebtSide.suppliers);
      expect(o.advancesKopecks, 500);
      expect(o.advancesCount, 2);
    });

    test('сторона допускается и в форме запроса (customers, suppliers)', () {
      expect(
        overviewOf(overviewJson(side: 'customers')).side,
        DebtSide.customers,
      );
      expect(
        overviewOf(overviewJson(side: 'suppliers')).side,
        DebtSide.suppliers,
      );
    });

    test('нет as_of, нет заметки о сроке, нет переплат', () {
      final o = overviewOf(overviewJson(asOf: null, assumed: false));
      expect(o.asOf, isNull);
      expect(o.assumedCount, 0);
      expect(o.advancesCount, 0);
    });

    test('незнакомые источник срока и корзина переживаются', () {
      final o = overviewOf(
        overviewJson(
          items: [itemJson('Покупатель 001', 100, source: 'новый')],
          buckets: [bucketJson('новая', 100, 1, 10000)],
        ),
      );
      expect(o.items.single.termSource, TermSource.client);
      expect(o.buckets.single.key, 'новая');
    });

    test('пустой клиент', () {
      final o = overviewOf(
        overviewJson(
          items: [],
          total: 0,
          count: 0,
          overdue: 0,
          overdueCount: 0,
          matched: 0,
        ),
      );
      expect(o.isEmpty, isTrue);
    });

    test('повреждённое — ApiBadResponse', () {
      final bad = <String, Map<String, Object?>>{
        'нет суммы': {...overviewJson()}..remove('total_kopecks'),
        'сумма строкой': {...overviewJson(), 'total_kopecks': '100'},
        'сторона': {...overviewJson(), 'side': 'x'},
        'дата': {...overviewJson(), 'as_of': '29.09.2026'},
        'дата не строка': {...overviewJson(), 'as_of': 5},
        'корзины не список': {...overviewJson(), 'buckets': 'x'},
        'строка не объект': {
          ...overviewJson(),
          'items': [1],
        },
        'overdue не bool': overviewJson(
          items: [itemJson('A', 1)..['overdue'] = 'да'],
        ),
        'возраст строкой': overviewJson(
          items: [itemJson('A', 1)..['oldest_age_days'] = '5'],
        ),
        'имя не строка': overviewJson(
          items: [itemJson('A', 1)..['counterparty'] = 7],
        ),
      };
      for (final e in bad.entries) {
        expect(
          () => overviewOf(e.value),
          throwsA(isA<ApiBadResponse>()),
          reason: e.key,
        );
      }
    });

    test('«ещё» добавляет страницу и берёт итоги из новой', () {
      final first = overviewOf(overviewJson(more: 1));
      final next = overviewOf(
        overviewJson(
          items: [itemJson('Покупатель 005', 5)],
          more: 0,
          total: 123,
        ),
      );
      final joined = first.withMore(next);
      expect(joined.items, hasLength(5));
      expect(joined.moreCount, 0);
      expect(joined.totalKopecks, 123);
    });
  });

  group('карточка', () {
    test('обычный ответ', () {
      final c = cardOf(cardJson());
      expect(c.counterparty, 'Покупатель 001');
      expect(c.documents, hasLength(2));
      expect(c.documents.first.ageDays, 90);
      expect(c.history.last.amountKopecks, 40000000);
      expect(c.termSource, TermSource.client);
      expect(c.clientTermDays, 14);
    });

    test('срок контрагента и договор', () {
      expect(
        cardOf(cardJson(source: 'counterparty', term: 30)).termSource,
        TermSource.counterparty,
      );
      expect(cardOf(cardJson(source: 'contract', term: null)).termDays, isNull);
    });

    test('документ без даты и без возраста', () {
      final c = cardOf(
        cardJson(
          documents: [
            {
              'document_date': null,
              'amount_kopecks': 5,
              'due_date': null,
              'days_overdue': 0,
              'age_days': null,
              'age_assumed': true,
            },
          ],
        ),
      );
      expect(c.documents.single.documentDate, isNull);
      expect(c.documents.single.ageAssumed, isTrue);
    });

    test('повреждённое — ApiBadResponse', () {
      final bad = <Map<String, Object?>>[
        {...cardJson(), 'amount_kopecks': null},
        {...cardJson(), 'side': 'x'},
        {...cardJson(), 'documents': 'x'},
        cardJson(
          history: [
            {'month': 'x', 'amount_kopecks': 1},
          ],
        ),
        cardJson(
          history: [
            {'month': null, 'amount_kopecks': 1},
          ],
        ),
      ];
      for (final json in bad) {
        expect(() => cardOf(json), throwsA(isA<ApiBadResponse>()));
      }
    });
  });

  test('значения сервера закрытого списка', () {
    expect(
      {for (final v in DebtSort.values) v.code},
      {'amount', 'age', 'name'},
    );
    expect(
      {for (final v in DebtFilter.values) v.code},
      {'all', 'overdue', 'over30', 'large'},
    );
    expect(DebtFilter.fromCode('мусор'), DebtFilter.all);
    expect(DebtSide.fromCode('x'), isNull);
  });
}
