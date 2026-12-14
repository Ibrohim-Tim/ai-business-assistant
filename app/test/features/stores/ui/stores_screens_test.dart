import 'package:app/features/charts/ui/chart_details.dart' show DetailValueRow;
import 'package:app/app/router.dart' show storePath;
import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/stores/data/stores_models.dart' show MonthPart;
import 'package:app/features/stores/ui/store_filter.dart';
import 'package:app/features/stores/ui/stores_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/expenses_fixture.dart';
import '../../../support/roboto.dart';
import '../../../support/stores_fixture.dart';

const nb = '\u{A0}';

Future<void> tapVisible(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      f,
      180,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<StoresFixture> openMore(
  WidgetTester t, {
  bool hasSplit = true,
  StoreFilterStore? filterStore,
  ExpensesFixture? expenses,
}) async {
  final scope = StoreScope();
  final fixture = StoresFixture(hasSplit: hasSplit, scope: scope);
  await pumpShell(
    t,
    stores: fixture.api,
    storeScope: scope,
    storeFilter: filterStore ?? MemoryStoreFilterStore(),
    expenses: expenses,
  );
  await openTab(t, 'Ещё');
  return fixture;
}

DetailValueRow row(WidgetTester t, String label) => t.widget<DetailValueRow>(
  find.byWidgetPredicate((w) => w is DetailValueRow && w.label == label),
);

void main() {
  setUpAll(loadRoboto);

  group('«Ещё»', () {
    testWidgets(
      'строки «Магазины» и «Сотрудники» только при тестовой разбивке',
      (t) async {
        await openMore(t);
        expect(find.byKey(const Key('open-stores')), findsOneWidget);
        expect(find.byKey(const Key('open-employees')), findsOneWidget);
      },
    );

    testWidgets('у клиента без разбивки строк нет, фильтра нет', (t) async {
      await openMore(t, hasSplit: false);
      expect(find.byKey(const Key('open-stores')), findsNothing);
      expect(find.byKey(const Key('open-employees')), findsNothing);
    });

    testWidgets('экраны не подключены: строк нет', (t) async {
      await pumpShell(t);
      await openTab(t, 'Ещё');
      expect(find.byKey(const Key('open-stores')), findsNothing);
    });
  });

  group('«Магазины»', () {
    Future<StoresFixture> open(
      WidgetTester t, {
      StoreFilterStore? store,
    }) async {
      final f = await openMore(t, filterStore: store);
      await tapVisible(t, find.byKey(const Key('open-stores')));
      return f;
    }

    testWidgets(
      'список: работающие и закрытые, выручка, прибыль, метка «тест»',
      (t) async {
        final f = await open(t);
        expect(f.overviews, [('year', null)]);
        final s1 = t.widget<DetailValueRow>(find.byKey(const Key('store-S1')));
        expect(s1.value, '6${nb}000${nb}000$nb₽');
        expect(s1.notes[0], 'Работает, сотрудников: 6');
        expect(s1.notes[1], 'Расходы 4${nb}500${nb}000$nb₽');
        expect(s1.notes[2], 'Прибыль 1${nb}500${nb}000$nb₽');
        expect(s1.notes.last, 'тест');
        final s2 = t.widget<DetailValueRow>(find.byKey(const Key('store-S2')));
        expect(s2.notes[0], startsWith('Закрыт '));
        expect(s2.notes[0], contains('2026'));
        expect(s2.onOpen, isNotNull);
        expect(find.text(testNote), findsOneWidget);
        // подпись переключателя периода
        expect(find.text('Всё'), findsOneWidget);
      },
    );

    testWidgets('итог по компании: выручка, склад и офис, расходы, прибыль', (
      t,
    ) async {
      await open(t);
      await t.scrollUntilVisible(
        find.text('Итог по компании'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(row(t, 'Выручка').value, '10${nb}000${nb}000$nb₽');
      expect(row(t, 'Склад и офис').value, '900${nb}000$nb₽');
      expect(row(t, 'Расходы').value, '9${nb}200${nb}000$nb₽');
      expect(row(t, 'Прибыль').value, '800${nb}000$nb₽');
    });

    testWidgets('переключатель периода запрашивает сервер', (t) async {
      final f = await open(t);
      await tapVisible(t, find.byKey(const Key('option-stores-range-all')));
      expect(f.overviews.last, ('all', null));
      await tapVisible(t, find.byKey(const Key('option-stores-range-month')));
      expect(f.overviews.last, ('month', null));
    });

    testWidgets('столбцы нарисованы, подписи месяцев короткие', (t) async {
      await open(t);
      expect(find.byKey(const Key('stores-bars')), findsOneWidget);
      expect(monthTick('2026-01'), 'янв 26');
      expect(monthTick('2025-12'), 'дек 25');
      expect(monthTick('плохо'), 'плохо');
    });

    testWidgets('фильтр магазина: выбор сужает список и запоминается', (
      t,
    ) async {
      final store = MemoryStoreFilterStore();
      final f = await open(t, store: store);
      await tapVisible(t, find.byKey(const Key('store-filter')));
      expect(find.text('Все магазины'), findsWidgets);
      expect(
        find.textContaining('Фильтр действует на «Расходы» и «Магазины»'),
        findsOneWidget,
      );
      // у закрытого магазина в листе стоит дата закрытия
      expect(
        find.descendant(
          of: find.byKey(const Key('store-option-S2')),
          matching: find.textContaining('закрыт '),
        ),
        findsOneWidget,
      );
      // оба магазина в листе помечены «тест»
      for (final code in ['S1', 'S2']) {
        expect(
          find.descendant(
            of: find.byKey(Key('store-option-$code')),
            matching: find.byKey(const Key('test-badge')),
          ),
          findsOneWidget,
        );
      }
      await t.tap(find.byKey(const Key('store-option-S1')));
      await t.pumpAndSettle();
      expect(f.scope.id, s1Id);
      expect(store.value, s1Id);
      expect(f.overviews.last, ('year', s1Id));
      expect(find.byKey(const Key('store-S2')), findsNothing);
      expect(find.text('Итог по магазину'), findsOneWidget);
      expect(find.text('Склад и офис'), findsNothing);
      // «Все магазины» возвращает общий список
      await tapVisible(t, find.byKey(const Key('store-filter')));
      await t.tap(find.byKey(const Key('store-option-all')));
      await t.pumpAndSettle();
      expect(f.scope.id, isNull);
      expect(store.value, isNull);
      expect(find.byKey(const Key('store-S2')), findsOneWidget);
    });

    testWidgets('сегменты столбца идут в порядке справочника', (t) async {
      final ids = orderedParts(
        [
          MonthPart.fromJson({'store_id': s2Id, 'revenue_kopecks': 1}),
          MonthPart.fromJson({'store_id': s1Id, 'revenue_kopecks': 2}),
        ],
        [s1Id, s2Id],
      ).map((p) => p.storeId).toList();
      expect(ids, [s1Id, s2Id]);
    });

    testWidgets('сохранённый магазин восстанавливается при запуске', (t) async {
      final f = await open(t, store: MemoryStoreFilterStore(s1Id));
      expect(f.scope.id, s1Id);
      expect(f.overviews.last, ('year', s1Id));
      expect(find.byKey(const Key('store-S2')), findsNothing);
    });

    testWidgets('сохранённого магазина у клиента нет: фильтр сбрасывается', (
      t,
    ) async {
      final store = MemoryStoreFilterStore(
        '99999999-9999-4999-8999-999999999999',
      );
      final f = await open(t, store: store);
      expect(f.scope.id, isNull);
      expect(store.value, isNull);
    });
  });

  group('«Магазин»: путь без id', () {
    testWidgets('карточка без id ничего не запрашивает и ничего не рисует', (
      t,
    ) async {
      final f = await openMore(t);
      GoRouter.of(t.element(find.byType(Scaffold).first)).go(storePath);
      await t.pumpAndSettle();
      expect(f.cards, isEmpty);
      expect(find.byKey(const Key('store-per-m2')), findsNothing);
    });
  });

  group('«Магазин»: закрытый магазин без сотрудников', () {
    testWidgets('выручки на сотрудника нет, среднего рядом нет', (t) async {
      await openMore(t);
      await tapVisible(t, find.byKey(const Key('open-stores')));
      await tapVisible(t, find.byKey(const Key('store-S2')));
      final perEmp = t.widget<DetailValueRow>(
        find.byKey(const Key('store-per-employee')),
      );
      expect(perEmp.value, 'Нет данных');
      expect(perEmp.notes, isEmpty);
      final perM2 = t.widget<DetailValueRow>(
        find.byKey(const Key('store-per-m2')),
      );
      expect(perM2.notes, isNotEmpty);
    });
  });

  group('«Магазин»', () {
    testWidgets('карточка: итоги, статьи, сравнение с средним', (t) async {
      final f = await openMore(t);
      await tapVisible(t, find.byKey(const Key('open-stores')));
      await tapVisible(t, find.byKey(const Key('store-S1')));
      expect(f.cards, [(s1Id, 'year')]);
      expect(find.text('Магазин №1 (ул. Тестовая)'), findsWidgets);
      expect(row(t, 'Выручка').value, '6${nb}000${nb}000$nb₽');
      expect(row(t, 'Сотрудников').value, '6');
      expect(find.byKey(const Key('test-badge')), findsOneWidget);
      expect(row(t, 'Закупка товара').notes.single, '66,7% расходов магазина');
      expect(row(t, 'Аренда').notes.single, '33,3% расходов магазина');
      final perM2 = t.widget<DetailValueRow>(
        find.byKey(const Key('store-per-m2')),
      );
      expect(perM2.value, '60${nb}000$nb₽');
      expect(perM2.notes.single, 'В среднем по магазинам 50${nb}000$nb₽');
      final perEmp = t.widget<DetailValueRow>(
        find.byKey(const Key('store-per-employee')),
      );
      expect(perEmp.value, '1${nb}000${nb}000$nb₽');
    });

    testWidgets('период карточки запрашивает сервер', (t) async {
      final f = await openMore(t);
      await tapVisible(t, find.byKey(const Key('open-stores')));
      await tapVisible(t, find.byKey(const Key('store-S1')));
      await tapVisible(t, find.byKey(const Key('option-store-range-all')));
      expect(f.cards.last, (s1Id, 'all'));
    });
  });

  group('«Расходы» и общий фильтр магазина', () {
    testWidgets('строка фильтра есть, выбор магазина перезапрашивает расходы', (
      t,
    ) async {
      final ef = ExpensesFixture();
      await openMore(t, expenses: ef);
      await tapVisible(t, find.byKey(const Key('open-expenses')));
      expect(find.byKey(const Key('store-filter')), findsOneWidget);
      verify(() => ef.api.overview(any(), period: any(named: 'period')))
          .called(1);
      await tapVisible(t, find.byKey(const Key('store-filter')));
      await t.tap(find.byKey(const Key('store-option-S2')));
      await t.pumpAndSettle();
      verify(() => ef.api.overview(any(), period: any(named: 'period')))
          .called(1);
      expect(find.text('Магазин №2 (ул. Выдуманная)'), findsOneWidget);
    });

    testWidgets('у клиента без разбивки фильтра на «Расходах» нет', (t) async {
      final ef = ExpensesFixture();
      await openMore(t, hasSplit: false, expenses: ef);
      await tapVisible(t, find.byKey(const Key('open-expenses')));
      expect(find.byKey(const Key('store-filter')), findsNothing);
    });

    testWidgets('экраны магазинов не подключены: фильтра на «Расходах» нет', (
      t,
    ) async {
      final ef = ExpensesFixture();
      await pumpShell(t, expenses: ef);
      await openTab(t, 'Ещё');
      await tapVisible(t, find.byKey(const Key('open-expenses')));
      expect(find.byKey(const Key('store-filter')), findsNothing);
    });
  });

  group('«Сотрудники»', () {
    Future<StoresFixture> open(WidgetTester t) async {
      final f = await openMore(t);
      await tapVisible(t, find.byKey(const Key('open-employees')));
      return f;
    }

    testWidgets('подпись «Видно только владельцу», ФОТ и группы по отделам', (
      t,
    ) async {
      final f = await open(t);
      expect(find.byKey(const Key('employees-owner-only')), findsOneWidget);
      expect(f.employeeCalls, [('', null, 'name')]);
      expect(
        t
            .widget<DetailValueRow>(find.byKey(const Key('employees-payroll')))
            .value,
        '200${nb}000$nb₽',
      );
      expect(find.text('Магазин S1: 3 чел.'), findsOneWidget);
      expect(find.text('Видно только владельцу'), findsOneWidget);
      final fired = row(t, 'Дроздов Глеб Георгиевич');
      expect(fired.notes.last, startsWith('Уволен '));
      expect(fired.notes.last, contains('2026'));
      expect(find.text('Офис: 1 чел.'), findsOneWidget);
      expect(
        row(t, 'Громов Виктор Владимирович').notes.first,
        'продавец-кассир',
      );
      expect(find.text('ФОТ за декабрь 2026'), findsOneWidget);
    });

    testWidgets('поиск и сортировка идут на сервер', (t) async {
      final f = await open(t);
      await t.enterText(find.byKey(const Key('employees-search')), 'Директор');
      await t.pumpAndSettle();
      expect(f.employeeCalls.last, ('Директор', null, 'name'));
      expect(find.text('Береzin'), findsNothing);
      expect(find.byKey(const Key('employee-e1')), findsOneWidget);
      expect(find.byKey(const Key('employee-e2')), findsNothing);
      await t.enterText(find.byKey(const Key('employees-search')), '');
      await t.pumpAndSettle();
      await tapVisible(
        t,
        find.byKey(const Key('option-employees-sort-payroll')),
      );
      expect(f.employeeCalls.last, ('', null, 'payroll'));
    });

    testWidgets('фильтр по отделу', (t) async {
      final f = await open(t);
      await tapVisible(t, find.byKey(const Key('employees-dept-$deptO')));
      expect(f.employeeCalls.last, ('', deptO, 'name'));
      expect(find.byKey(const Key('employee-e1')), findsOneWidget);
      expect(find.byKey(const Key('employee-e2')), findsNothing);
      await tapVisible(t, find.byKey(const Key('employees-dept-all')));
      expect(f.employeeCalls.last, ('', null, 'name'));
    });
  });
}
