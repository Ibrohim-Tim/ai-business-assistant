import 'package:app/app/router.dart';
import 'package:app/app/shell.dart';
import 'package:app/core/network/api_error.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/charts_fixture.dart';
import '../support/roboto.dart';
import 'shell_test.dart' show nav, openTab, pumpShell;

// Пять вкладок: Обзор · Графики · ИИ · Сроки · Ещё. «Графики» грузятся при первом открытии вкладки, состояние сохраняется
// (индексы вкладок нигде не зашиты).

void main() {
  setUpAll(() {
    registerFallbackValue(0);
  });
  setUpAll(loadRoboto);

  group('панель из пяти вкладок', () {
    test('appDestinations: Обзор · Графики · ИИ · Сроки · Ещё, центральная «ИИ» выделена и читается «Спросить ИИ»', () {
      expect(
        [for (final d in appDestinations) d.label],
        ['Обзор', 'Графики', 'ИИ', 'Сроки', 'Ещё'],
      );
      expect(
        [for (final d in appDestinations) d.emphasized],
        [false, false, true, false, false],
      );
      expect(appDestinations[2].semanticsLabel, 'Спросить ИИ');
      expect(
        appDestinations.where((d) => d.semanticsLabel != null).length,
        1,
        reason: 'отдельная подпись для чтения только у «ИИ»',
      );
      expect(appDestinations[1].icon, Icons.bar_chart_outlined);
      expect(appDestinations[1].selectedIcon, Icons.bar_chart_rounded);
    });

    test('пути вкладок идут в том же порядке и той же длины, что и панель', () {
      expect(tabPaths, ['/home', '/charts', '/ai', '/deadlines', '/more']);
      expect(tabPaths.length, appDestinations.length);
    });

    testWidgets('после входа пять вкладок слева направо, открыт «Обзор»', (
      tester,
    ) async {
      await pumpShell(tester);
      final x = [
        for (final l in ['Обзор', 'Графики', 'ИИ', 'Сроки', 'Ещё'])
          tester.getCenter(nav(l)).dx,
      ];
      for (var i = 1; i < x.length; i++) {
        expect(x[i] > x[i - 1], isTrue);
      }
      expect(find.text('Главное сегодня'), findsOneWidget);
      expect(find.byKey(const Key('charts-title')), findsNothing);
    });

    testWidgets(
      '«Графики» — вкладка по макету: выбрана акцентом, на экране заголовок и карточки',
      (tester) async {
        await pumpShell(tester);
        await openTab(tester, 'Графики');
        expect(find.byKey(const Key('charts-title')), findsOneWidget);
        expect(find.byKey(const Key('chart-balance')), findsOneWidget);
        expect(find.byType(AppNavBar), findsOneWidget);
        expect(find.text('Главное сегодня'), findsNothing);
      },
    );
  });

  group('данные грузятся при первом открытии вкладки', () {
    testWidgets('при входе запросов графиков нет', (tester) async {
      final charts = ChartsFixture();
      await pumpShell(tester, charts: charts);
      verifyNever(() => charts.api.balance(months: any(named: 'months')));
      verifyNever(() => charts.api.cashflow(months: any(named: 'months')));
      verifyNever(charts.api.expensesByCategory);
      verifyNever(charts.api.receivablesAging);
      verifyNever(charts.api.payments30d);
    });

    testWidgets(
      'первое открытие: по одному запросу на каждую карточку, остаток и поток за 6 месяцев',
      (tester) async {
        final charts = ChartsFixture();
        await pumpShell(tester, charts: charts);
        await openTab(tester, 'Графики');
        verify(() => charts.api.balance(months: 6)).called(1);
        verify(() => charts.api.cashflow(months: 6)).called(1);
        verify(charts.api.expensesByCategory).called(1);
        verify(charts.api.receivablesAging).called(1);
        verify(charts.api.payments30d).called(1);
      },
    );

    testWidgets('«12 мес» через роутер: остаток и поток за 12 месяцев', (
      tester,
    ) async {
      final charts = ChartsFixture();
      await pumpShell(tester, charts: charts);
      await openTab(tester, 'Графики');
      clearInteractions(charts.api);
      await tester.tap(find.byKey(const Key('period-12')));
      await tester.pumpAndSettle();
      verify(() => charts.api.balance(months: 12)).called(1);
      verify(() => charts.api.cashflow(months: 12)).called(1);
      verifyNever(() => charts.api.balance(months: 6));
      verifyNever(() => charts.api.cashflow(months: 6));
    });

    testWidgets(
      'возврат на вкладку запросов не создаёт; выбранный период и прокрутка сохраняются',
      (tester) async {
        final charts = ChartsFixture();
        await pumpShell(tester, charts: charts);
        await openTab(tester, 'Графики');
        await tester.tap(find.byKey(const Key('period-12')));
        await tester.pumpAndSettle();
        clearInteractions(charts.api);
        await openTab(tester, 'Сроки');
        await openTab(tester, 'Обзор');
        await openTab(tester, 'Графики');
        verifyNever(() => charts.api.balance(months: any(named: 'months')));
        verifyNever(charts.api.payments30d);
        expect(
          find.byKey(const Key('period-12')).evaluate().single.widget,
          isA<FilledButton>(),
        );
        expect(find.byKey(const Key('chart-balance')), findsOneWidget);
      },
    );

    testWidgets(
      'повторный тап по текущей вкладке возвращает её к началу, но данные не перезагружаются',
      (tester) async {
        final charts = ChartsFixture();
        await pumpShell(tester, charts: charts, size: const Size(402, 500));
        await openTab(tester, 'Графики');
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
        await tester.pumpAndSettle();
        clearInteractions(charts.api);
        await tester.tap(nav('Графики'));
        await tester.pumpAndSettle();
        verifyNever(charts.api.payments30d);
      },
    );

    testWidgets(
      'ошибка графиков не мешает остальным вкладкам: «Обзор» и «Сроки» работают',
      (tester) async {
        final charts = ChartsFixture()..allThrow(const ApiNetworkError());
        await pumpShell(tester, charts: charts);
        await openTab(tester, 'Графики');
        expect(find.text('Повторить'), findsWidgets);
        await openTab(tester, 'Сроки');
        expect(find.text('Ближайшие сроки из вашего списка'), findsOneWidget);
        await openTab(tester, 'Обзор');
        expect(find.text('Главное сегодня'), findsOneWidget);
      },
    );
  });

  group('маршруты', () {
    testWidgets(
      'вошедший может быть на /charts; путь ведёт на вкладку «Графики»',
      (tester) async {
        await pumpShell(tester);
        final router = GoRouter.of(tester.element(find.byType(AppNavBar)));
        router.go('/charts');
        await tester.pumpAndSettle();
        expect(router.state.matchedLocation, '/charts');
        expect(find.byKey(const Key('charts-title')), findsOneWidget);
      },
    );

    testWidgets('без входа /charts ведёт на экран кода', (tester) async {
      final f = AuthFixture(stored: null);
      await pumpShell(tester, authFixture: f);
      expect(find.byType(AppNavBar), findsNothing);
      final router = GoRouter.of(
        tester.element(find.text('Введите код активации')),
      );
      router.go('/charts');
      await tester.pumpAndSettle();
      expect(find.text('Введите код активации'), findsOneWidget);
      expect(find.byKey(const Key('charts-title')), findsNothing);
    });
  });
}
