import 'package:app/features/stores/data/stores_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/stores_fixture.dart';

void main() {
  group('разбор валовой прибыли', () {
    test('без данных о себестоимости margin нет, список месяцев пуст', () {
      final o = StoresOverview.fromJson(overviewJson('year'));
      expect(o.margin, isNull);
      for (final s in o.stores) {
        expect(s.margin, isNull);
      }
      final c = StoreCard.fromJson(storeJson(s1Id, 'year'));
      expect(c.margin, isNull);
      expect(c.marginMonths, isEmpty);
    });

    test(
      'ответ старого сервера без ключей margin читается как «нет данных»',
      () {
        final json = overviewJson('year')
          ..remove('margin')
          ..['stores'] = [
            for (final r in overviewJson('year')['stores']! as List)
              Map<String, Object?>.of(r as Map<String, Object?>)
                ..remove('margin'),
          ];
        final o = StoresOverview.fromJson(json);
        expect(o.margin, isNull);
        expect(o.stores.every((s) => s.margin == null), isTrue);
        final card = storeJson(s1Id, 'year')
          ..remove('margin')
          ..remove('margin_months');
        expect(StoreCard.fromJson(card).margin, isNull);
        expect(StoreCard.fromJson(card).marginMonths, isEmpty);
      },
    );

    test('поля строки, итога и покрытия', () {
      final o = StoresOverview.fromJson(overviewJson('year', withMargin: true));
      final s1 = o.stores.first.margin!;
      expect(s1.revenueCosted, 500000000);
      expect(s1.cost, 215000000);
      expect(s1.grossProfit, 285000000);
      expect(s1.marginBps, 5700);
      expect(s1.markupBps, 13256);
      expect(s1.noCostRevenue, 12000000);
      expect(s1.suspectRevenue, 0);
      expect(s1.from!.year, 2026);
      expect(s1.from!.month, 1);
      expect(s1.from!.day, 1);
      expect(s1.to!.month, 6);
      expect(s1.to!.day, 26);
      expect(s1.findings.single.kind, MarginFinding.costAbovePrice);
      expect(s1.findings.single.lines, 3);
      expect(s1.findings.single.amount, 1240000);
      final total = o.margin!;
      expect(total.revenueCosted, 800000000);
      expect(total.grossProfit, 435000000);
      expect(total.findings.map((f) => f.kind), [
        MarginFinding.costAbovePrice,
        MarginFinding.costProbableError,
      ]);
    });

    test('карточка магазина: месяцы по возрастанию, у месяца покрытия нет', () {
      final c = StoreCard.fromJson(storeJson(s1Id, 'year', withMargin: true));
      expect(c.margin!.grossProfit, 285000000);
      expect(c.marginMonths.map((m) => m.month), ['2026-02', '2026-03']);
      expect(c.marginMonths.first.view.grossProfit, 110000000);
      expect(c.marginMonths.first.view.from, isNull);
      expect(c.marginMonths.first.view.to, isNull);
      expect(c.marginMonths.last.view.noCostRevenue, 12000000);
    });

    test('проценты null остаются null, а не нулём', () {
      final v = MarginView.fromJson({
        'revenue_costed_kopecks': 0,
        'cost_kopecks': 0,
        'gross_profit_kopecks': 0,
        'margin_bps': null,
        'markup_bps': null,
        'no_cost_revenue_kopecks': 500,
        'suspect_revenue_kopecks': 0,
        'findings': <Object?>[],
        'from': null,
        'to': null,
      });
      expect(v.marginBps, isNull);
      expect(v.markupBps, isNull);
      expect(v.noCostRevenue, 500);
      expect(v.findings, isEmpty);
    });

    test('незнакомый вид находки читается, а не ломает ответ', () {
      final v = MarginView.fromJson({
        'findings': [
          {'kind': 'новое_на_сервере', 'lines': 2, 'amount_kopecks': 7},
          {'lines': 1},
        ],
      });
      expect(v.findings.length, 2);
      expect(v.findings.first.kind, 'новое_на_сервере');
      expect(v.findings.last.kind, '');
      expect(v.findings.last.amount, 0);
    });

    test('сломанный тип поля — ошибка разбора (cubit читает её как «ответ повреждён»)', () {
      expect(
        () => MarginView.fromJson({'gross_profit_kopecks': 'много'}),
        throwsA(isA<TypeError>()),
      );
    });
  });
}
