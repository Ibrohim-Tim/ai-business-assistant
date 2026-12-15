import 'package:app/app/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../../app/shell_test.dart' show pumpShell;
import '../../../support/control_fixture.dart';
import '../../../support/expenses_fixture.dart';
import '../../../support/roboto.dart';

// Входы на экран «Расходы»: из «Ещё», из подробностей диаграммы расходов на «Графиках» и на «Обзоре». Под каждым корнем лежат статья и
// «Требует проверки», а «назад» возвращает туда, откуда пришли.

final Finder detailTitle = find.byKey(const Key('detail-title'));
final Finder link = find.byKey(const Key('open-expenses-screen'));

String titleOf(WidgetTester tester) => tester.widget<Text>(detailTitle).data!;

String locationOf(WidgetTester tester) =>
    GoRouter.of(tester.element(detailTitle)).state.uri.toString();

Future<void> openDetail(WidgetTester tester, String path) async {
  await pumpShell(tester, expenses: ExpensesFixture());
  GoRouter.of(tester.element(find.byKey(const Key('overview-title')))).go(path);
  await tester.pumpAndSettle();
}

Future<void> pressLink(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    link,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(link);
  await tester.pumpAndSettle();
}

Future<void> back(WidgetTester tester) async {
  GoRouter.of(tester.element(detailTitle)).pop();
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadRoboto);

  for (final c in [
    (chartsExpensesPath, chartsExpensesAllPath, 'Графики'),
    (homeExpensesPath, homeExpensesAllPath, 'Обзор'),
  ]) {
    group('из подробностей расходов: ${c.$3}', () {
      testWidgets(
        'ссылка открывает «Расходы» под своим корнем, без панели вкладок',
        (tester) async {
          await openDetail(tester, c.$1);
          expect(titleOf(tester), 'Расходы по статьям');
          await pressLink(tester);
          expect(titleOf(tester), 'Расходы');
          expect(locationOf(tester), c.$2);
          expect(find.byKey(const Key('nav-Ещё')), findsNothing);
          expect(find.byKey(const Key('expenses-total')), findsOneWidget);
          // кнопка «назад» названа по месту, откуда пришли
          // название «Расходы по статьям» длиннее четверти панели, поэтому видимая подпись «Назад», а место названо для чтения с экрана
          expect(find.text('Назад'), findsWidgets);
          expect(
            tester.getSemantics(find.byKey(const Key('detail-back'))).label,
            'Назад к расходам по статьям',
          );
          expect(find.text('Ещё'), findsNothing);
        },
      );

      testWidgets(
        'статья и «Требует проверки» лежат под тем же корнем, «назад» идёт по цепочке',
        (tester) async {
          await openDetail(tester, c.$1);
          await pressLink(tester);
          await tester.tap(find.byKey(const Key('category-Аренда')));
          await tester.pumpAndSettle();
          expect(titleOf(tester), 'Аренда');
          expect(locationOf(tester), startsWith('${c.$2}/category?'));
          await back(tester);
          expect(titleOf(tester), 'Расходы');
          await tester.tap(find.byKey(const Key('expenses-plaque')));
          await tester.pumpAndSettle();
          expect(titleOf(tester), 'Требует проверки');
          expect(locationOf(tester), '${c.$2}/review');
          await back(tester);
          await back(tester);
          // подробности диаграммы на месте и прокручены к ссылке, откуда ушли (заголовок выше, список ленивый)
          expect(link, findsOneWidget);
          expect(GoRouter.of(tester.element(link)).state.uri.toString(), c.$1);
        },
      );
    });
  }

  testWidgets('из «Ещё»: прежний корень и «назад» в «Ещё»', (tester) async {
    await pumpShell(tester, expenses: ExpensesFixture());
    await tester.tap(find.byKey(const Key('nav-Ещё')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open-expenses')));
    await tester.pumpAndSettle();
    expect(locationOf(tester), expensesPath);
    expect(find.text('Ещё'), findsWidgets);
    await tester.tap(find.byKey(const Key('category-Аренда')));
    await tester.pumpAndSettle();
    expect(locationOf(tester), startsWith('$expensesPath/category?'));
  });

  test('пути: у каждого корня экран, статья и проверка', () {
    for (final root in expensesRoots) {
      expect(
        expensesPaths,
        containsAll([root, '$root/category', '$root/review']),
      );
      expect(isDetailPath(root), isTrue);
      expect(isDetailPath('$root/category'), isTrue);
      expect(isDetailPath('$root/review'), isTrue);
    }
    expect(
      expenseReviewUri(chartsExpensesAllPath),
      '/charts/expenses/all/review',
    );
    expect(
      expenseCategoryUri(homeExpensesAllPath, 'А Б', 'month', '2026-09'),
      startsWith('/home/expenses/all/category?name='),
    );
    expect(isDetailPath('/charts/expenses/other'), isFalse);
  });

  group('счётчик важных находок у строки «Контроль учёта» в «Ещё»', () {
    Future<void> openMore(WidgetTester tester, ControlFixture f) async {
      await pumpShell(tester, control: f);
      await tester.tap(find.byKey(const Key('nav-Ещё')));
      await tester.pumpAndSettle();
    }

    testWidgets('есть важные: число и подпись для чтения с экрана', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await openMore(tester, ControlFixture()..summaryReturns(3));
      expect(find.byKey(const Key('control-count')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('control-count')),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(
          RegExp('Контроль учёта. 3 важных замечания к учёту'),
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('важных нет или запрос не удался: числа нет', (tester) async {
      await openMore(tester, ControlFixture()..summaryReturns(0));
      expect(find.byKey(const Key('control-count')), findsNothing);
      expect(find.byKey(const Key('open-control')), findsOneWidget);
    });

    testWidgets('число общее с карточкой «Обзора»: один запрос на оба места', (
      tester,
    ) async {
      final f = ControlFixture()..summaryReturns(2);
      await pumpShell(tester, control: f);
      await tester.tap(find.byKey(const Key('nav-Ещё')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('control-count')), findsOneWidget);
      verify1(f);
    });

    testWidgets('без ControlApi числа и обращений нет', (tester) async {
      await pumpShell(tester);
      await tester.tap(find.byKey(const Key('nav-Ещё')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('control-count')), findsNothing);
    });

    testWidgets('после «Отметить проверенным» число обновляется', (
      tester,
    ) async {
      final f = ControlFixture()..summaryReturns(2);
      await pumpShell(tester, control: f);
      await tester.tap(find.byKey(const Key('nav-Ещё')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open-control')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('finding-cash_accumulates|cash|2026-09')),
      );
      await tester.pumpAndSettle();
      f.summaryReturns(1);
      await tester.ensureVisible(find.byKey(const Key('mark-checked')));
      await tester.tap(find.byKey(const Key('mark-checked')));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(detailTitle)).pop();
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const Key('control-count')),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
    });
  });
}

void verify1(ControlFixture f) {
  // сводка запрошена один раз на карточку «Обзора» и строку «Ещё» вместе
  var calls = 0;
  try {
    // ignore: invalid_use_of_visible_for_testing_member
    calls = f.summaryCalls;
  } on Object {
    calls = -1;
  }
  expect(calls, 1);
}
