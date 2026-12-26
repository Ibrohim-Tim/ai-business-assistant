import 'package:app/app/ui/detail_page.dart' show DetailValueRow;
import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/stores/data/stores_models.dart';
import 'package:app/features/stores/ui/store_filter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/roboto.dart';
import '../../../support/stores_fixture.dart';

// Раздел «Сотрудники» зависит от штата, а не от магазинов; без данных по сотрудникам вместо списка заглушка сервера.

const _title = 'Данных о сотрудниках пока нет';
const _trading =
    'Продажи по сотрудникам не загружены. Когда они появятся, здесь будет выручка по каждому.';
const _noTrade = 'Когда они появятся, они будут здесь.';

Future<StoresFixture> openMoreWith(
  WidgetTester t, {
  bool hasSplit = true,
  bool? hasStaff,
  bool sales = false,
  bool noEmployeeData = false,
  bool trading = true,
  Size size = const Size(402, 874),
  Brightness? brightness,
}) async {
  if (brightness != null) {
    t.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
  }
  final scope = StoreScope();
  final f = StoresFixture(
    hasSplit: hasSplit,
    hasStaff: hasStaff,
    sales: sales,
    noEmployeeData: noEmployeeData,
    trading: trading,
    scope: scope,
  );
  await pumpShell(t, size: size, stores: f.api, storeScope: scope);
  await openTab(t, 'Ещё');
  return f;
}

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

void main() {
  setUpAll(loadRoboto);

  group('разбор ответа', () {
    test(
      'has_staff: нет поля это «штата нет», чужой тип это повреждённый ответ',
      () {
        expect(Dimensions.fromJson(const {}).hasStaff, isFalse);
        expect(
          () => Dimensions.fromJson(const {'has_staff': 'yes'}),
          throwsA(isA<TypeError>()),
        );
        expect(Dimensions.fromJson(const {'has_staff': true}).hasStaff, isTrue);
        expect(const Dimensions.empty().hasStaff, isFalse);
      },
    );

    test('заглушка: берётся только полный блок с заголовком', () {
      EmployeesPlaceholder? parse(Object? p) =>
          EmployeesReport.fromJson({'placeholder': p}).placeholder;
      final ok = parse({'title': 'Заголовок', 'text': 'Текст'});
      expect(ok?.title, 'Заголовок');
      expect(ok?.text, 'Текст');
      expect(EmployeesReport.fromJson(const {}).placeholder, isNull);
      expect(parse('строка'), isNull);
      expect(parse(<String, Object?>{'title': 'Только заголовок'}), isNull);
      expect(parse(<String, Object?>{'text': 'Только текст'}), isNull);
      expect(parse({'title': '', 'text': 'Текст'}), isNull);
      expect(parse({'title': 3, 'text': 'Текст'}), isNull);
      expect(parse({'title': 'Заголовок', 'text': 3}), isNull);
      expect(parse({'title': 'Заголовок', 'text': null}), isNull);
    });
  });

  group('«Ещё»: строка «Сотрудники» по штату', () {
    testWidgets('штат есть, магазинов нет: только «Сотрудники»', (t) async {
      await openMoreWith(t, hasSplit: false, hasStaff: true);
      expect(find.byKey(const Key('open-employees')), findsOneWidget);
      expect(find.byKey(const Key('open-stores')), findsNothing);
      expect(find.byKey(const Key('more-sections-card')), findsOneWidget);
    });

    testWidgets('магазины есть, штата нет: только «Магазины»', (t) async {
      await openMoreWith(t, hasStaff: false);
      expect(find.byKey(const Key('open-stores')), findsOneWidget);
      expect(find.byKey(const Key('open-employees')), findsNothing);
    });

    testWidgets('ни магазинов, ни штата: ни одной из двух строк', (t) async {
      await openMoreWith(t, hasSplit: false, hasStaff: false);
      expect(find.byKey(const Key('open-stores')), findsNothing);
      expect(find.byKey(const Key('open-employees')), findsNothing);
      // пустой карточки без строк тоже нет
      expect(find.byKey(const Key('more-sections-card')), findsNothing);
    });

    testWidgets('продажи магазинов и штат: «Сотрудники» видна', (t) async {
      await openMoreWith(t, sales: true, hasStaff: true);
      expect(find.byKey(const Key('open-stores')), findsOneWidget);
      expect(find.byKey(const Key('open-employees')), findsOneWidget);
    });

    testWidgets('обе строки лежат в одной карточке', (t) async {
      await openMoreWith(t);
      final card = find.ancestor(
        of: find.byKey(const Key('open-stores')),
        matching: find.byType(Column),
      );
      expect(
        find.descendant(
          of: card.first,
          matching: find.byKey(const Key('open-employees')),
        ),
        findsOneWidget,
      );
    });
  });

  group('«Сотрудники»: заглушка', () {
    testWidgets('торгующий бизнес: заголовок и текст про продажи', (t) async {
      final f = await openMoreWith(
        t,
        hasSplit: false,
        hasStaff: true,
        noEmployeeData: true,
      );
      await tapVisible(t, find.byKey(const Key('open-employees')));
      expect(f.employeeCalls, hasLength(1));
      expect(find.byKey(const Key('employees-placeholder')), findsOneWidget);
      expect(
        find.byKey(const Key('employees-placeholder-text')),
        findsOneWidget,
      );
      expect(find.text(_title), findsOneWidget);
      expect(find.text(_trading), findsOneWidget);
      expect(find.byKey(const Key('employees-owner-only')), findsOneWidget);
    });

    testWidgets('бизнес без торговли: короткий текст', (t) async {
      await openMoreWith(
        t,
        hasSplit: false,
        hasStaff: true,
        noEmployeeData: true,
        trading: false,
      );
      await tapVisible(t, find.byKey(const Key('open-employees')));
      expect(find.text(_title), findsOneWidget);
      expect(find.text(_noTrade), findsOneWidget);
      expect(find.text(_trading), findsNothing);
    });

    testWidgets('нет нулей, поиска, сортировки, ФОТ и отделов', (t) async {
      await openMoreWith(
        t,
        hasSplit: false,
        hasStaff: true,
        noEmployeeData: true,
      );
      await tapVisible(t, find.byKey(const Key('open-employees')));
      expect(find.byKey(const Key('employees-search')), findsNothing);
      expect(find.byKey(const Key('employees-sort-name')), findsNothing);
      expect(find.byKey(const Key('employees-payroll')), findsNothing);
      expect(find.byKey(const Key('employees-dept-all')), findsNothing);
      expect(find.textContaining('Сотрудников:'), findsNothing);
      expect(find.textContaining('ФОТ'), findsNothing);
      expect(find.textContaining('0'), findsNothing);
    });

    testWidgets('есть данные: заглушки нет, поиск и ФОТ на месте', (t) async {
      await openMoreWith(t);
      await tapVisible(t, find.byKey(const Key('open-employees')));
      expect(find.byKey(const Key('employees-placeholder')), findsNothing);
      expect(find.byKey(const Key('employees-search')), findsOneWidget);
      expect(find.byKey(const Key('employees-payroll')), findsOneWidget);
      expect(find.text(_title), findsNothing);
    });

    testWidgets(
      'ошибка загрузки это не заглушка: «Повторить» и без текста заглушки',
      (t) async {
        final f = await openMoreWith(t);
        when(
          () => f.api.employees(
            query: any(named: 'query'),
            departmentId: any(named: 'departmentId'),
            sort: any(named: 'sort'),
          ),
        ).thenThrow(StateError('сбой'));
        await tapVisible(t, find.byKey(const Key('open-employees')));
        expect(find.text('Повторить'), findsOneWidget);
        expect(find.byKey(const Key('employees-placeholder')), findsNothing);
        expect(find.text(_title), findsNothing);
      },
    );

    for (final size in [
      const Size(320, 800),
      const Size(390, 844),
      const Size(430, 932),
    ]) {
      for (final b in [Brightness.light, Brightness.dark]) {
        testWidgets('${size.width.toInt()} pt, $b', (t) async {
          await openMoreWith(
            t,
            hasSplit: false,
            hasStaff: true,
            noEmployeeData: true,
            size: size,
            brightness: b,
          );
          await tapVisible(t, find.byKey(const Key('open-employees')));
          expect(t.takeException(), isNull);
          expect(find.byKey(const Key('employees-placeholder-text')), findsOne);
        });
      }
    }
  });

  group('«Магазин»: блок сотрудников', () {
    testWidgets('есть сотрудники: число', (t) async {
      await openMoreWith(t);
      await tapVisible(t, find.byKey(const Key('open-stores')));
      await tapVisible(t, find.byKey(const Key('store-S1')));
      final r = t.widget<DetailValueRow>(
        find.byWidgetPredicate(
          (w) => w is DetailValueRow && w.label == 'Сотрудников',
        ),
      );
      expect(r.value, '6');
      expect(find.byKey(const Key('store-no-employees')), findsNothing);
    });

    testWidgets('сотрудников нет: вместо нуля пометка', (t) async {
      await openMoreWith(t);
      await tapVisible(t, find.byKey(const Key('open-stores')));
      await tapVisible(t, find.byKey(const Key('store-S2')));
      expect(find.text('Данных о сотрудниках пока нет'), findsOneWidget);
      expect(find.text(storeNoEmployeesNote), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is DetailValueRow && w.label == 'Сотрудников',
        ),
        findsNothing,
      );
    });
  });
}
