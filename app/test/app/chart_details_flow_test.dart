import 'package:app/app/router.dart';
import 'package:app/app/shell.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/charts_fixture.dart';
import '../support/roboto.dart';
import '../support/pin_ui.dart';
import 'shell_test.dart' show maxIosScale, nav, openTab, pumpShell;

// Детали вкладки «Графики» (макеты 2–5): переходы из карточек и назад, панель вкладок скрыта, положение списка сохраняется,
// Cubit общие с карточками (открытие детали запросов не даёт), допустимые пути, переключатель месяца расходов, таблица значений.

const List<String> detailIds = [
  'balance',
  'expenses',
  'receivables',
  'payments',
  'profit',
];
const Map<String, String> detailPath = {
  'balance': chartsBalancePath,
  'expenses': chartsExpensesPath,
  'receivables': chartsReceivablesPath,
  'payments': chartsPaymentsPath,
  'profit': chartsProfitPath,
};

Finder chosen(String key) => find.descendant(
  of: find.byKey(Key(key)),
  matching: find.byType(FilledButton),
);

Finder open(String id) => find.byKey(Key('detail-open-$id'));

GoRouter routerOf(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first));

Future<void> openDetail(WidgetTester tester, String id) async {
  // список ленивый, а scrollUntilVisible листает только вниз: сначала наверх, при любом порядке вызовов
  tester
      .state<ScrollableState>(find.byType(Scrollable).first)
      .position
      .jumpTo(0);
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    open(id),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  // строка заголовка не должна оказаться под панелью вкладок
  await Scrollable.ensureVisible(
    tester.element(open(id)),
    alignment: 0.2,
    duration: Duration.zero,
  );
  await tester.pumpAndSettle();
  await tester.tap(open(id));
  await tester.pumpAndSettle();
}

Future<void> openChartsTab(
  WidgetTester tester, {
  ChartsFixture? charts,
  Size size = const Size(402, 874),
  double textScale = 1.0,
}) async {
  await pumpShell(
    tester,
    charts: charts ?? ChartsFixture(),
    size: size,
    textScale: textScale,
  );
  await openTab(tester, 'Графики');
}

void main() {
  setUpAll(() {
    registerFallbackValue(0);
  });
  setUpAll(loadRoboto);

  group('пути деталей', () {
    test('допустимы ровно пять путей внутри ветки «Графики»', () {
      expect(chartDetailPaths, [
        '/charts/balance',
        '/charts/expenses',
        '/charts/receivables',
        '/charts/payments',
        '/charts/profit',
      ]);
      for (final p in chartDetailPaths) {
        expect(p.startsWith('$chartsPathRoot/'), isTrue);
        expect(isDetailPath(p), isTrue);
        expect(isSignedInPath(p), isTrue);
        expect(tabPaths.contains(p), isFalse);
        expect(detailOriginOf(p), DetailOrigin.charts);
      }
      expect(isSignedInPath('/charts/income'), isFalse);
      expect(isSignedInPath('/charts/balance/x'), isFalse);
      expect(isSignedInPath('/charts/'), isFalse);
      expect(isDetailPath('/charts'), isFalse);
      expect(isDetailPath('/home'), isFalse);
    });

    test('допустимы ровно пять путей внутри ветки «Обзор»', () {
      expect(homeDetailPaths, [
        '/home/balance',
        '/home/expenses',
        '/home/receivables',
        '/home/payments',
        '/home/profit',
      ]);
      for (final p in homeDetailPaths) {
        expect(p.startsWith('$homePathRoot/'), isTrue);
        expect(isDetailPath(p), isTrue);
        expect(isSignedInPath(p), isTrue);
        expect(tabPaths.contains(p), isFalse);
        expect(detailOriginOf(p), DetailOrigin.overview);
      }
      expect(isSignedInPath('/home/income'), isFalse);
      expect(isSignedInPath('/home/balance/x'), isFalse);
      expect(isSignedInPath('/home/'), isFalse);
      expect(isSignedInPath('/home/charts'), isFalse);
    });

    test('происхождение по префиксу «/home/», сам «/home» и похожие пути — не «Обзор»', () {
      expect(detailOriginOf('/home'), DetailOrigin.charts);
      expect(detailOriginOf('/homework'), DetailOrigin.charts);
      expect(detailOriginOf('/home/balance'), DetailOrigin.overview);
      expect(detailOriginOf('/charts/balance'), DetailOrigin.charts);
      expect(detailOriginOf('/charts'), DetailOrigin.charts);
    });

    test('подробности «Обзора» и «Графиков» не пересекаются и зеркальны', () {
      expect(
        [for (final p in homeDetailPaths) p.substring(homePathRoot.length)],
        [for (final p in chartDetailPaths) p.substring(chartsPathRoot.length)],
      );
      expect({...homeDetailPaths}.intersection({...chartDetailPaths}), isEmpty);
    });
  });

  group('переход карточка → деталь → назад', () {
    for (final id in detailIds) {
      testWidgets(
        '«$id»: деталь без панели вкладок, запросов нет, назад возвращает',
        (tester) async {
          final charts = ChartsFixture();
          await openChartsTab(tester, charts: charts);
          clearInteractions(charts.api);
          await openDetail(tester, id);
          expect(routerOf(tester).state.matchedLocation, detailPath[id]);
          expect(find.byKey(const Key('detail-title')), findsOneWidget);
          expect(find.byKey(const Key('detail-back')), findsOneWidget);
          expect(find.byType(AppNavBar), findsNothing);
          expect(find.byKey(const Key('charts-title')), findsNothing);
          // данные те же Cubit: открытие детали не создаёт ни одного запроса
          verifyNoMoreInteractions(charts.api);

          await tester.tap(find.byKey(const Key('detail-back')));
          await tester.pumpAndSettle();
          expect(routerOf(tester).state.matchedLocation, chartsPathRoot);
          expect(open(id), findsOneWidget);
          expect(find.byType(AppNavBar), findsOneWidget);
          expect(find.byKey(const Key('detail-title')), findsNothing);
          verifyNoMoreInteractions(charts.api);
        },
      );
    }

    testWidgets(
      'жест «назад» системы (Android) и вызов pop возвращают на вкладку',
      (tester) async {
        await openChartsTab(tester);
        await openDetail(tester, 'expenses');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(open('expenses'), findsOneWidget);
        expect(find.byType(AppNavBar), findsOneWidget);
      },
    );

    testWidgets('жест от левого края (iOS) возвращает на вкладку', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await openChartsTab(tester);
        await openDetail(tester, 'payments');
        final g = await tester.startGesture(const Offset(5, 300));
        for (var i = 0; i < 10; i++) {
          await g.moveBy(const Offset(35, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await g.up();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('detail-title')),
          findsNothing,
          reason: routerOf(tester).state.matchedLocation,
        );
        expect(open('payments'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('положение главного списка сохраняется при возврате', (
      tester,
    ) async {
      final charts = ChartsFixture();
      await openChartsTab(tester, charts: charts, size: const Size(402, 600));
      ScrollPosition position() =>
          tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      position().jumpTo(position().maxScrollExtent);
      await tester.pumpAndSettle();
      final before = position().pixels;
      expect(before, greaterThan(300));
      await tester.tap(open('payments'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('detail-title')), findsOneWidget);
      await tester.tap(find.byKey(const Key('detail-back')));
      await tester.pumpAndSettle();
      expect(position().pixels, before);
      expect(find.byKey(const Key('chart-payments')), findsOneWidget);
    });

    testWidgets(
      'список прокручен ровно до конца: после «назад» то же место (запас под скрытую панель)',
      (tester) async {
        await openChartsTab(tester, size: const Size(402, 600));
        ScrollPosition position() => tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;
        // ленивый список: протяжённость уточняется по мере постройки, поэтому прыгаем в конец, пока она не перестанет расти
        var last = -1.0;
        for (var i = 0; i < 30 && position().maxScrollExtent != last; i++) {
          last = position().maxScrollExtent;
          position().jumpTo(last);
          await tester.pumpAndSettle();
        }
        expect(
          position().pixels,
          position().maxScrollExtent,
          reason: 'предусловие: прокручено до самого конца',
        );
        final before = position().pixels;
        await tester.tap(open('payments'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('detail-title')), findsOneWidget);
        await tester.tap(find.byKey(const Key('detail-back')));
        await tester.pumpAndSettle();
        expect(position().pixels, before);
        expect(
          position().pixels,
          position().maxScrollExtent,
          reason: 'и по-прежнему в самом конце',
        );
      },
    );

    testWidgets(
      'при возврате на вкладку из другой вкладки деталь остаётся открытой',
      (tester) async {
        // панель на детали скрыта, но ветка хранит стек: переход на другую вкладку извне (роутер) и обратно возвращает деталь
        await openChartsTab(tester);
        await openDetail(tester, 'receivables');
        final router = routerOf(tester);
        router.go('/deadlines');
        await tester.pumpAndSettle();
        expect(find.byType(AppNavBar), findsOneWidget);
        router.go('/charts/receivables');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('detail-title')), findsOneWidget);
        expect(find.byType(AppNavBar), findsNothing);
      },
    );
  });

  group('запросы при полном обходе: каждая метрика грузится ровно столько раз, сколько нужно', () {
    testWidgets(
      'вкладка, смена периода, обход всех деталей, быстрые выборы месяца, возврат на «Обзор» и обратно',
      (tester) async {
        final charts = ChartsFixture();
        await openChartsTab(tester, charts: charts);
        // вкладка: по запросу на метрику
        verify(() => charts.api.balance(months: 6)).called(1);
        verify(() => charts.api.cashflow(months: 6)).called(1);
        verify(charts.api.expensesByCategory).called(1);
        verify(charts.api.receivablesAging).called(1);
        verify(charts.api.payments30d).called(1);
        verifyNever(charts.api.expensesLastMonth);

        // смена периода: по запросу остатка и потока на каждую
        await tester.tap(find.byKey(const Key('period-12')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('period-6')));
        await tester.pumpAndSettle();
        verify(() => charts.api.balance(months: 12)).called(1);
        verify(() => charts.api.cashflow(months: 12)).called(1);
        verify(() => charts.api.balance(months: 6)).called(1);
        verify(() => charts.api.cashflow(months: 6)).called(1);
        clearInteractions(charts.api);

        // обход всех деталей дважды, с выбором месяца без ожидания между нажатиями
        for (var round = 0; round < 2; round++) {
          for (final id in detailIds) {
            await openDetail(tester, id);
            if (id == 'expenses') {
              await tester.tap(find.byKey(const Key('month-last')));
              await tester.tap(find.byKey(const Key('month-this')));
              await tester.tap(find.byKey(const Key('month-last')));
              await tester.pumpAndSettle();
              await tester.tap(find.byKey(const Key('month-this')));
              await tester.pumpAndSettle();
            }
            await tester.tap(find.byKey(const Key('detail-back')));
            await tester.pumpAndSettle();
          }
        }
        // единственный новый запрос за оба обхода: прошлый месяц расходов, один раз
        verify(charts.api.expensesLastMonth).called(1);
        verifyNoMoreInteractions(charts.api);

        // уход с вкладки и возврат: запросов нет
        await openTab(tester, 'Обзор');
        await openTab(tester, 'Графики');
        verifyNoMoreInteractions(charts.api);
      },
    );
  });

  group('допустимые пути', () {
    testWidgets('неизвестный путь внутри /charts уводит на «Обзор»', (
      tester,
    ) async {
      await openChartsTab(tester);
      final router = routerOf(tester);
      router.go('/charts/income');
      await tester.pumpAndSettle();
      expect(router.state.matchedLocation, '/home');
      expect(find.byType(AppNavBar), findsOneWidget);
    });

    testWidgets(
      'прямой путь на деталь открывает деталь, данные грузятся один раз',
      (tester) async {
        final charts = ChartsFixture();
        await pumpShell(tester, charts: charts);
        routerOf(tester).go(chartsPaymentsPath);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('detail-title')), findsOneWidget);
        verify(charts.api.payments30d).called(1);
        verify(() => charts.api.balance(months: 6)).called(1);
        // «назад» без вкладки под деталью ведёт на саму вкладку
        await tester.tap(find.byKey(const Key('detail-back')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('charts-title')), findsOneWidget);
      },
    );
  });

  group('«Деньги на счёте»: деталь без прогноза', () {
    testWidgets('крупное число, график с осью и единицей, таблица месяцев', (
      tester,
    ) async {
      await openChartsTab(tester);
      await openDetail(tester, 'balance');
      expect(find.text('Деньги на счёте'), findsWidgets);
      expect(find.byType(LineChartView), findsOneWidget);
      expect(find.byType(ChartSemantics), findsOneWidget);
      expect(find.textContaining('прогноз'), findsNothing);
      expect(find.textContaining('Прогноз'), findsNothing);
      final points = sampleBalance().points;
      for (var i = 0; i < points.length; i++) {
        expect(find.byKey(Key('detail-row-$i')), findsOneWidget);
      }
      expect(find.byKey(Key('detail-row-${points.length}')), findsNothing);
    });

    testWidgets('крупный шрифт: график заменён, таблица остаётся одна', (
      tester,
    ) async {
      await openChartsTab(tester, textScale: maxIosScale);
      await openDetail(tester, 'balance');
      expect(find.byType(LineChartView), findsNothing);
      expect(find.byType(ValueRows), findsNothing);
      expect(find.byKey(const Key('detail-row-0')), findsOneWidget);
    });
  });

  group('«Расходы по статьям»: месяц и сравнение', () {
    testWidgets(
      'открытие — этот месяц из общего Cubit; «прошлый» грузится один раз',
      (tester) async {
        final charts = ChartsFixture();
        await openChartsTab(tester, charts: charts);
        clearInteractions(charts.api);
        await openDetail(tester, 'expenses');
        expect(find.byKey(const Key('month-last')), findsOneWidget);
        expect(find.byKey(const Key('month-this')), findsOneWidget);
        expect(chosen('month-this'), findsOneWidget);
        verifyNever(charts.api.expensesLastMonth);
        await tester.tap(find.byKey(const Key('month-last')));
        await tester.pumpAndSettle();
        verify(charts.api.expensesLastMonth).called(1);
        verifyNever(charts.api.expensesByCategory);
        expect(chosen('month-last'), findsOneWidget);
        // обратно и снова: данные уже есть, запросов нет
        await tester.tap(find.byKey(const Key('month-this')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('month-last')));
        await tester.pumpAndSettle();
        verifyNoMoreInteractions(charts.api);
      },
    );

    testWidgets(
      'строки статей: сумма, доля, было, изменение; «Остальные статьи» с числом статей',
      (tester) async {
        await openChartsTab(tester);
        await openDetail(tester, 'expenses');
        final chart = sampleExpenses();
        for (var i = 0; i < chart.items.length; i++) {
          expect(find.byKey(Key('detail-row-$i')), findsOneWidget);
        }
        expect(find.text('Остальные статьи'), findsWidgets);
        expect(find.text('Статей: 3'), findsOneWidget);
        expect(find.textContaining('Изменение: +'), findsWidgets);
        expect(find.byKey(const Key('detail-previous')), findsOneWidget);
      },
    );
  });

  group('«Кто должен» и «Платежи на 30 дней»', () {
    testWidgets('все корзины с суммой, просрочка отдельной строкой', (
      tester,
    ) async {
      await openChartsTab(tester);
      await openDetail(tester, 'receivables');
      expect(find.byKey(const Key('detail-row-0')), findsOneWidget);
      expect(find.byKey(const Key('detail-overdue')), findsOneWidget);
      expect(find.text('Не просрочено'), findsOneWidget);
    });

    testWidgets('платежи: недели, окно в подзаголовке, отдельные числа', (
      tester,
    ) async {
      await openChartsTab(tester);
      await openDetail(tester, 'payments');
      expect(find.byKey(const Key('detail-subtitle')), findsOneWidget);
      for (var i = 0; i < 5; i++) {
        expect(find.byKey(Key('detail-row-$i')), findsOneWidget);
      }
      expect(find.byType(BarChartView), findsOneWidget);
      expect(find.byKey(const Key('detail-unknown')), findsOneWidget);
    });
  });

  testWidgets(
    'панель вкладок на деталях скрыта, на остальных вкладках на месте',
    (tester) async {
      await openChartsTab(tester);
      expect(nav('Графики'), findsOneWidget);
      await openDetail(tester, 'balance');
      expect(nav('Графики'), findsNothing);
      await tester.tap(find.byKey(const Key('detail-back')));
      await tester.pumpAndSettle();
      expect(nav('Графики'), findsOneWidget);
    },
  );

  group('деталь открыта, а сессия или доступ закрылись', () {
    testWidgets(
      'блокировка в фоне: деталь уходит, после разблокировки «Обзор», данные грузятся заново',
      (tester) async {
        final f = AuthFixture();
        final charts = ChartsFixture();
        final h = await pumpShell(tester, authFixture: f, charts: charts);
        await openTab(tester, 'Графики');
        await openDetail(tester, 'expenses');
        h.auth.onAppPaused();
        f.now = f.now.add(const Duration(minutes: 6));
        f.faceIdReturns([UnlockResult.cancelled, UnlockResult.success]);
        await h.auth.onAppResumed();
        await tester.pumpAndSettle();
        expect(find.text('Введите код'), findsOneWidget);
        expect(find.byKey(const Key('detail-title')), findsNothing);
        expect(find.byType(AppNavBar), findsNothing);
        await tester.tap(faceIdKey);
        await tester.pumpAndSettle();
        expect(find.byType(AppNavBar), findsOneWidget);
        expect(find.text('Главное сегодня'), findsOneWidget);
        expect(find.byKey(const Key('detail-title')), findsNothing);
        // «Графики» открываются заново: новые запросы, деталь не восстановлена
        clearInteractions(charts.api);
        await openTab(tester, 'Графики');
        verify(() => charts.api.balance(months: 6)).called(1);
        expect(find.byKey(const Key('detail-title')), findsNothing);
      },
    );
  });
}
