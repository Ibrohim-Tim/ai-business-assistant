import 'dart:async';

import 'package:app/core/network/api_error.dart';
import 'package:app/features/expenses/data/expenses_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../app/shell_test.dart' show pumpShell;
import '../../../support/expenses_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/roboto.dart';

// Экраны «Расходы» через настоящее приложение (вкладка «Ещё», настоящий роутер): состояния, переключатель, переходы, назначение
// категории, крупный шрифт и узкий экран. Данные выдуманные (`expenses_fixture.dart`).

Future<void> openExpenses(
  WidgetTester tester,
  ExpensesFixture f, {
  double scale = 1,
  double width = 402,
}) async {
  await pumpShell(
    tester,
    expenses: f,
    textScale: scale,
    size: Size(width, 874),
  );
  await tester.tap(find.byKey(const Key('nav-Ещё')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('open-expenses')));
  await tester.pumpAndSettle();
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pump(); // прокрутка применяется со следующим кадром
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

final Finder title = find.byKey(const Key('detail-title'));

void expectTitle(WidgetTester tester, String text) =>
    expect(tester.widget<Text>(title).data, text);

void main() {
  setUpAll(loadRoboto);

  group('«Расходы»: состояния', () {
    testWidgets('данные: сумма, фраза сравнения, статьи, «Остальное», плашка', (
      tester,
    ) async {
      final f = ExpensesFixture();
      await openExpenses(tester, f);
      expectTitle(tester, 'Расходы');
      expect(find.byKey(const Key('detail-subtitle')), findsOneWidget);
      expect(find.text('Сентябрь 2026'), findsOneWidget);
      expect(find.byKey(const Key('expenses-total')), findsOneWidget);
      expect(
        find.text('На 8% меньше, чем за такой же срок августа'),
        findsOneWidget,
      );
      for (final name in ['Аренда', 'Закупки', 'Реклама', 'Без категории']) {
        expect(find.text(name), findsWidgets, reason: name);
      }
      expect(find.text('Остальное (3)'), findsOneWidget);
      expect(
        find.text('6% расходов без категории · Проверить'),
        findsOneWidget,
      );
      // у каждой статьи слова об изменении, не только цвет и стрелка
      expect(find.text('Выросли на 13%'), findsOneWidget);
      expect(find.text('Снизились на 7%'), findsOneWidget);
      expect(find.text('Раньше не было'), findsOneWidget);
      verify(() => f.api.overview(ExpensesRange.month, period: null)).called(1);
    });

    testWidgets('нет плашки и «Остальное», когда сервер их не прислал', (
      tester,
    ) async {
      final f = ExpensesFixture()
        ..overviewReturns(
          ExpensesOverview.fromJson(
            overviewJson(withPlaque: false, withOther: false),
          ),
        );
      await openExpenses(tester, f);
      expect(find.byKey(const Key('expenses-plaque')), findsNothing);
      expect(find.byKey(const Key('category-other')), findsNothing);
    });

    testWidgets('загрузка: заглушка, без данных', (tester) async {
      final f = ExpensesFixture();
      final never = Completer<ExpensesOverview>();
      when(() => f.api.overview(any(), period: any(named: 'period')))
          .thenAnswer((_) => never.future);
      await pumpShell(tester, expenses: f);
      await tester.tap(find.byKey(const Key('nav-Ещё')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open-expenses')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const Key('expenses-total')), findsNothing);
      expect(find.byKey(const Key('expenses-summary')), findsNothing);
    });

    testWidgets('ошибка сети: «Повторить» загружает снова', (tester) async {
      final f = ExpensesFixture()..overviewThrows(const ApiNetworkError());
      await openExpenses(tester, f);
      expect(find.text('Повторить'), findsOneWidget);
      f.overviewReturns(sampleOverview());
      await tester.tap(find.text('Повторить'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('expenses-total')), findsOneWidget);
      expect(find.text('Повторить'), findsNothing);
    });

    testWidgets('расходов нет: сообщение вместо кольца', (tester) async {
      final json = overviewJson()
        ..['total_kopecks'] = 0
        ..['categories'] = <Object>[]
        ..['other'] = null
        ..['uncategorized'] = null
        ..['comparison'] = null;
      final f = ExpensesFixture()
        ..overviewReturns(ExpensesOverview.fromJson(json));
      await openExpenses(tester, f);
      expect(find.byKey(const Key('expenses-empty')), findsOneWidget);
      expect(find.text('Расходов за период нет.'), findsOneWidget);
      expect(find.byKey(const Key('expenses-summary')), findsNothing);
    });

    testWidgets('данных у клиента ещё нет: текст сервера', (tester) async {
      final json = overviewJson()
        ..['as_of'] = null
        ..['period'] = null
        ..['total_kopecks'] = null
        ..['categories'] = <Object>[]
        ..['other'] = null
        ..['uncategorized'] = null
        ..['comparison'] = null
        ..['summary_text'] = 'Данных пока нет';
      final f = ExpensesFixture()
        ..overviewReturns(ExpensesOverview.fromJson(json));
      await openExpenses(tester, f);
      expect(find.byKey(const Key('expenses-nodata')), findsOneWidget);
      expect(find.text('Данных пока нет'), findsOneWidget);
    });
  });

  group('«Расходы»: переключатель и переходы', () {
    testWidgets('«Год» и «Всё» просят у сервера свой диапазон', (tester) async {
      final f = ExpensesFixture();
      await openExpenses(tester, f);
      clearInteractions(f.api);
      await tapKey(tester, 'option-year');
      verify(() => f.api.overview(ExpensesRange.year, period: null)).called(1);
      await tapKey(tester, 'option-all');
      verify(() => f.api.overview(ExpensesRange.all, period: null)).called(1);
      await tapKey(tester, 'option-month');
      verify(() => f.api.overview(ExpensesRange.month, period: null))
          .called(1); // первая загрузка уже учтена выше, это вторая
    });

    testWidgets(
      'строка периода есть во всех трёх режимах; сравнение только если сервер его дал',
      (tester) async {
        final f = ExpensesFixture();
        await openExpenses(tester, f);
        String period() =>
            tester.widget<Text>(find.byKey(const Key('expenses-period'))).data!;
        expect(period(), 'С 1 по 15 сентября 2026');
        expect(find.byKey(const Key('expenses-phrase')), findsOneWidget);

        Map<String, Object?> variant(
          String line, {
          Object? comparison = comparisonJson,
        }) => overviewJson(comparison: comparison)..['period_line'] = line;
        f.overviewReturns(
          ExpensesOverview.fromJson(
            variant('С 1 января по 15 сентября 2026', comparison: null),
          ),
        );
        await tapKey(tester, 'option-year');
        expect(period(), 'С 1 января по 15 сентября 2026');
        expect(
          find.byKey(const Key('expenses-phrase')),
          findsNothing,
          reason: 'прошлого периода в данных нет: сравнения нет',
        );

        f.overviewReturns(
          ExpensesOverview.fromJson(
            variant('Данные с 5 марта 2025', comparison: null),
          ),
        );
        await tapKey(tester, 'option-all');
        expect(period(), 'Данные с 5 марта 2025');
        expect(find.byKey(const Key('expenses-phrase')), findsNothing);
        expect(find.byKey(const Key('expenses-total')), findsOneWidget);

        f.overviewReturns(
          ExpensesOverview.fromJson(variant('С 1 января по 15 сентября 2026')),
        );
        await tapKey(tester, 'option-year');
        expect(
          find.byKey(const Key('expenses-phrase')),
          findsOneWidget,
          reason: 'сравнение вернулось, когда сервер его дал',
        );
      },
    );

    testWidgets('нет строки периода в ответе: ничего не рисуется', (
      tester,
    ) async {
      final f = ExpensesFixture();
      f.overviewReturns(
        ExpensesOverview.fromJson(overviewJson()..remove('period_line')),
      );
      await openExpenses(tester, f);
      expect(find.byKey(const Key('expenses-period')), findsNothing);
      expect(find.byKey(const Key('expenses-total')), findsOneWidget);
    });

    testWidgets('статья открывает экран статьи с диапазоном и периодом', (
      tester,
    ) async {
      final f = ExpensesFixture();
      await openExpenses(tester, f);
      await tapKey(tester, 'category-Аренда');
      expectTitle(tester, 'Аренда');
      verify(
        () => f.api.category(
          'Аренда',
          range: ExpensesRange.month,
          period: '2026-09',
          by: ExpensesBreakdown.suppliers,
        ),
      ).called(1);
    });

    testWidgets('«Всё»: период в запрос статьи не уходит', (tester) async {
      final f = ExpensesFixture();
      await openExpenses(tester, f);
      await tapKey(tester, 'option-all');
      await tapKey(tester, 'category-Аренда');
      verify(
        () => f.api.category(
          'Аренда',
          range: ExpensesRange.all,
          period: null,
          by: ExpensesBreakdown.suppliers,
        ),
      ).called(1);
    });

    testWidgets('плашка и строка «Без категории» ведут в «Требует проверки»', (
      tester,
    ) async {
      final f = ExpensesFixture();
      await openExpenses(tester, f);
      await tapKey(tester, 'expenses-plaque');
      expectTitle(tester, 'Требует проверки');
      Navigator.of(tester.element(title)).pop();
      await tester.pumpAndSettle();
      await tapKey(tester, 'category-Требует проверки');
      expectTitle(tester, 'Требует проверки');
    });
  });

  group('экран статьи', () {
    testWidgets('сумма, фраза, 12 месяцев, поставщики, примечание', (
      tester,
    ) async {
      final f = ExpensesFixture();
      await openExpenses(tester, f);
      await tapKey(tester, 'category-Аренда');
      expect(find.byKey(const Key('category-total')), findsOneWidget);
      expect(
        find.text('На 8% меньше, чем за такой же срок августа'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('category-months')), findsOneWidget);
      expect(find.byKey(const Key('bar-2026-08')), findsOneWidget);
      expect(find.text('Поставщик 001'), findsOneWidget);
      expect(find.text('Без поставщика'), findsOneWidget);
      expect(
        find.text('Расходы считаются по дате оплаты (кассовый метод).'),
        findsOneWidget,
      );
    });

    testWidgets('«По платежам» просит платежи и показывает документ и дату', (
      tester,
    ) async {
      final f = ExpensesFixture();
      await openExpenses(tester, f);
      await tapKey(tester, 'category-Аренда');
      await tapKey(tester, 'option-payments');
      verify(
        () => f.api.category(
          'Аренда',
          range: ExpensesRange.month,
          period: '2026-09',
          by: ExpensesBreakdown.payments,
        ),
      ).called(1);
      expect(
        find.text('Поставщик 001 · Списание с расчетного счета'),
        findsOneWidget,
      );
      expect(
        find.text('Без поставщика · Документ'),
        findsOneWidget,
        reason: 'виден и последний платёж списка, а не только первый',
      );
    });

    testWidgets('крупный шрифт: вместо столбцов таблица месяцев', (
      tester,
    ) async {
      final f = ExpensesFixture();
      await openExpenses(tester, f, scale: 2);
      await tapKey(tester, 'category-Аренда');
      expect(find.byKey(const Key('bar-2026-08')), findsNothing);
      expect(find.text('август 2026'), findsOneWidget);
    });

    testWidgets('ошибка: «Повторить»', (tester) async {
      final f = ExpensesFixture();
      await openExpenses(tester, f);
      f.categoryThrows(const ApiServerError(500));
      await tapKey(tester, 'category-Аренда');
      expect(find.text('Повторить'), findsOneWidget);
    });
  });

  group('«Требует проверки»', () {
    Future<void> openReview(
      WidgetTester tester,
      ExpensesFixture f, {
      double scale = 1,
    }) async {
      await openExpenses(tester, f, scale: scale);
      await tapKey(tester, 'expenses-plaque');
    }

    testWidgets('платежи с кнопками «Назначить» и счётчиком', (tester) async {
      final f = ExpensesFixture();
      await openReview(tester, f);
      expect(find.byKey(const Key('assign-u0')), findsOneWidget);
      expect(find.byKey(const Key('assign-u1')), findsOneWidget);
      expect(find.byKey(const Key('review-count')), findsOneWidget);
      expect(find.text('Поставщик 003'), findsOneWidget);
    });

    testWidgets('назначение: лист статей, «Запомнить» и запрос', (
      tester,
    ) async {
      final f = ExpensesFixture();
      await openReview(tester, f);
      await tapKey(tester, 'assign-u0');
      expect(find.text('Выберите статью'), findsOneWidget);
      expect(find.byKey(const Key('remember-switch')), findsOneWidget);
      await tester.tap(find.byKey(const Key('remember-switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('choose-Закупки')));
      await tester.pumpAndSettle();
      verify(() => f.api.assign('u0', 'Закупки', remember: true)).called(1);
      // после сохранения список читается заново
      verify(() => f.api.review(offset: 0)).called(2);
    });

    testWidgets('платёж без поставщика: «Запомнить» не предлагается', (
      tester,
    ) async {
      final f = ExpensesFixture();
      await openReview(tester, f);
      await tapKey(tester, 'assign-u1');
      expect(find.byKey(const Key('remember-switch')), findsNothing);
      await tester.tap(find.byKey(const Key('choose-Аренда')));
      await tester.pumpAndSettle();
      verify(() => f.api.assign('u1', 'Аренда', remember: false)).called(1);
    });

    testWidgets('сбой сохранения: сообщение, платёж остаётся', (tester) async {
      final f = ExpensesFixture()..assignThrows(const ApiServerError(500));
      await openReview(tester, f);
      await tapKey(tester, 'assign-u0');
      await tester.tap(find.byKey(const Key('choose-Аренда')));
      await tester.pumpAndSettle();
      expect(find.text('Не удалось сохранить. Повторите.'), findsOneWidget);
      expect(find.byKey(const Key('assign-u0')), findsOneWidget);
    });

    testWidgets('«Отмена» листа ничего не отправляет', (tester) async {
      final f = ExpensesFixture();
      await openReview(tester, f);
      await tapKey(tester, 'assign-u0');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      verifyNever(
        () => f.api.assign(any(), any(), remember: any(named: 'remember')),
      );
    });

    testWidgets('пусто: сообщение', (tester) async {
      final f = ExpensesFixture()
        ..reviewReturns(
          const ExpenseReview(
            totalCount: 0,
            totalKopecks: 0,
            items: [],
            categories: [],
          ),
        );
      await openReview(tester, f);
      expect(find.byKey(const Key('review-empty')), findsOneWidget);
    });

    testWidgets('«Показать ещё» подгружает следующую страницу', (tester) async {
      final f = ExpensesFixture()
        ..reviewReturns(
          ExpenseReview.fromJson({...reviewJson(count: 2), 'total_count': 3}),
        );
      await openReview(tester, f);
      expect(find.byKey(const Key('review-more')), findsOneWidget);
      await tapKey(tester, 'review-more');
      verify(() => f.api.review(offset: 2)).called(1);
    });
  });

  group('крупный шрифт и узкий экран', () {
    for (final scale in [1.0, 2.0, 3.1176]) {
      testWidgets(
        '«Расходы» 320 pt, масштаб $scale: ничего не обрезано, цели не меньше 44 pt',
        (tester) async {
          final f = ExpensesFixture();
          await openExpenses(tester, f, scale: scale, width: 320);
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, 320);
          for (final key in [
            'option-month',
            'option-year',
            'option-all',
            'expenses-plaque',
            'category-Аренда',
          ]) {
            final finder = find.byKey(Key(key));
            await tester.ensureVisible(finder);
            expect(
              tester.getSize(finder).height,
              greaterThanOrEqualTo(44),
              reason: key,
            );
          }
        },
      );

      testWidgets(
        '«Требует проверки» 320 pt, масштаб $scale: ничего не обрезано, кнопка не меньше 44 pt',
        (tester) async {
          final f = ExpensesFixture();
          await openExpenses(tester, f, scale: scale, width: 320);
          await tapKey(tester, 'expenses-plaque');
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, 320);
          expect(
            tester.getSize(find.byKey(const Key('assign-u0'))).height,
            greaterThanOrEqualTo(44),
          );
        },
      );
    }
  });

  group('разбор ответов', () {
    test('нет обязательного ключа или не тот тип: ответ повреждён', () {
      for (final broken in [
        overviewJson()..remove('categories'),
        overviewJson()..['period_label'] = 5,
        overviewJson()..['total_kopecks'] = '1',
        overviewJson()
          ..['categories'] = [
            <String, Object?>{'name': 'x'},
          ],
      ]) {
        expect(
          () => ExpensesOverview.fromJson(broken),
          throwsA(isA<ApiBadResponse>()),
        );
      }
      expect(
        () => ExpenseReview.fromJson({
          ...reviewJson(),
          'categories': [1],
        }),
        throwsA(isA<ApiBadResponse>()),
      );
      expect(
        () => ExpenseCategoryDetail.fromJson(categoryJson()..remove('months')),
        throwsA(isA<ApiBadResponse>()),
      );
    });

    test('незнакомое направление читается как «нет сравнения»', () {
      final row = ExpenseCategoryRow.fromJson(
        categoryRowJson('X', 0, 1, 1, direction: 'sideways'),
      );
      expect(row.direction, ChangeDirection.none);
    });
  });
}
