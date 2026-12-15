import 'package:app/features/overview/data/highlights_models.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/stores/ui/store_filter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/charts_fixture.dart';
import '../../../support/overview_fixture.dart';
import '../../../support/roboto.dart';
import '../../../support/store_plate_driver.dart';
import '../../../support/stores_fixture.dart';

Future<void> tapKey(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void scrollToTop(WidgetTester t) {
  t.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
}

/// Выбор одного магазина ([id]) или «всех» (`null`) через плашку.
Future<void> pickStore(WidgetTester t, String? id) =>
    chooseStores(t, ids: id == null ? {s1Id, s2Id} : {id}, all: [s1Id, s2Id]);

void main() {
  setUpAll(loadRoboto);

  group('«Обзор»', () {
    testWidgets('фильтр магазина, пояснение и обновление плиток', (t) async {
      final scope = StoreScope();
      final stores = StoresFixture(scope: scope);
      final overview = OverviewFixture();
      await pumpShell(
        t,
        overview: overview,
        stores: stores.api,
        storeScope: scope,
        storeFilter: MemoryStoreFilterStore(),
      );
      expect(find.byKey(const Key('store-filter')), findsOneWidget);
      expect(find.byKey(const Key('store-scope-note')), findsNothing);
      expect(overview.highlightsCalls, 1);
      await pickStore(t, s1Id);
      expect(scope.ids, {s1Id});
      expect(
        find.text(
          'Выбран «Магазин №1 (ул. Тестовая)»: плитки поступлений, прибыли и расходов по нему, остальное по всей компании.',
        ),
        findsOneWidget,
      );
      // плитки запрошены заново с выбранным магазином (слой запросов читает его из общего объекта)
      // (счётчик фикстуры считает вызовы с прошлой проверки)
      expect(overview.highlightsCalls, 1);
      await pickStore(t, null);
      expect(scope.ids, isEmpty);
      expect(find.byKey(const Key('store-scope-note')), findsNothing);
      expect(overview.highlightsCalls, 1);
    });

    testWidgets('у клиента без разбивки и без экранов магазинов блока нет', (
      t,
    ) async {
      final noSplit = StoresFixture(hasSplit: false);
      await pumpShell(
        t,
        stores: noSplit.api,
        storeFilter: MemoryStoreFilterStore(),
      );
      expect(find.byKey(const Key('store-filter')), findsNothing);
      await pumpShell(t);
      expect(find.byKey(const Key('store-filter')), findsNothing);
    });

    test('плитка по магазину и по компании читается из ответа', () {
      HighlightTile? parse(Object? scope) => HighlightTile.parse({
        'id': 'income_7d',
        'value': '1 ₽',
        'caption': 'поступило',
        'tone': 'neutral',
        'target': 'balance',
        'scope': ?scope,
      });
      expect(parse('store')!.byStore, isTrue);
      expect(parse('company')!.byStore, isFalse);
      expect(parse(null)!.byStore, isFalse);
      expect(parse('что-то новое')!.byStore, isFalse);
    });
  });

  group('«Графики»', () {
    testWidgets('фильтр, пометки «по всей компании» и обновление рядов', (
      t,
    ) async {
      final scope = StoreScope();
      final stores = StoresFixture(scope: scope);
      final charts = ChartsFixture();
      await pumpShell(
        t,
        charts: charts,
        stores: stores.api,
        storeScope: scope,
        storeFilter: MemoryStoreFilterStore(),
      );
      await openTab(t, 'Графики');
      expect(find.byKey(const Key('store-filter')), findsOneWidget);
      expect(find.byKey(const Key('company-only-note')), findsNothing);
      verify(() => charts.api.cashflow(months: any(named: 'months'))).called(1);
      // дальше считаются только запросы после выбора магазина
      clearInteractions(charts.api);
      await pickStore(t, s1Id);
      expect(
        find.text(
          'Выбран «Магазин №1 (ул. Тестовая)»: доходы, расходы, прибыль и статьи расходов по нему, остальное по всей компании.',
        ),
        findsOneWidget,
      );
      // карточки сверху вниз: остаток, кто должен и платежи не делятся по магазинам, остальные делятся
      for (final (key, company) in [
        ('chart-balance', true),
        ('chart-income-expenses', false),
        ('chart-profit', false),
        ('chart-expenses', false),
        ('chart-receivables', true),
        ('chart-payments', true),
      ]) {
        await t.scrollUntilVisible(
          find.byKey(Key(key)),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byKey(const Key('company-only-note')),
          ),
          company ? findsOneWidget : findsNothing,
          reason: key,
        );
      }
      verify(() => charts.api.cashflow(months: any(named: 'months'))).called(1);
      // смена магазина заново загружает ровно ряды, которые от него зависят
      verify(charts.api.expensesByCategory).called(1);
      verify(charts.api.expensesLastMonth).called(1);
      scrollToTop(t);
      await t.pumpAndSettle();
      clearInteractions(charts.api);
      await pickStore(t, null);
      verify(() => charts.api.cashflow(months: any(named: 'months'))).called(1);
      // остаток, долги и платежи от магазина не зависят и заново не грузятся
      verifyNever(() => charts.api.balance(months: any(named: 'months')));
      verifyNever(charts.api.receivablesAging);
      verifyNever(charts.api.payments30d);
      expect(find.byKey(const Key('company-only-note')), findsNothing);
    });
  });

  test('подпись «по всей компании»', () {
    expect(companyOnlyLabel, 'по всей компании');
  });
}
