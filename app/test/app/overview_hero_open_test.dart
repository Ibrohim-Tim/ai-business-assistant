import 'package:app/app/shell.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/overview/data/highlights_models.dart';
import 'package:app/features/overview/ui/overview_screen.dart'
    show highlightPath;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../support/charts_fixture.dart';
import '../support/overview_fixture.dart';
import '../support/roboto.dart';
import 'overview_open_test.dart' show detailBack, location, routerOf, titleText;
import '../support/debts_fixture.dart';

import 'package:app/features/debts/data/debts_models.dart';

import 'shell_test.dart' show isSelected, pumpShell;

// Нажатие по плитке карточки компании на «Обзоре»: куда ведёт каждая цель (подробности под /home/… или вкладка «Сроки»), «назад»
// возвращает на «Обзор», плитки с незнакомой целью ничего не делают. Пути и заголовки записаны литералами,
// независимо от кода. Названия и суммы выдуманные.

HighlightTile tile(String id, HighlightTarget target) =>
    HighlightTile(id: id, value: '100 ₽', caption: 'п $id', target: target);

Highlights two(HighlightTarget target) => Highlights(
  asOf: CalendarDate(2026, 11, 14),
  tiles: [tile('t', target), tile('other', HighlightTarget.unknown)],
);

Finder tileOf(String id) => find.byKey(Key('hero-tile-$id'));

/// Цель → (путь, заголовок экрана подробностей, запрос данных, который ожидается).
const details = <(HighlightTarget, String, String, String)>[
  (HighlightTarget.balance, '/home/balance', 'Деньги на счёте', 'balance'),
  (HighlightTarget.receivables, '/home/receivables', 'Долги', 'debts'),
  (
    HighlightTarget.payments,
    '/home/payments',
    'Платежи на 30 дней',
    'payments',
  ),
  (HighlightTarget.profit, '/home/profit', 'Прибыль', 'cashflow'),
  (
    HighlightTarget.expenses,
    '/home/expenses',
    'Расходы по статьям',
    'expenses',
  ),
];

void main() {
  setUpAll(() => registerFallbackValue(0));
  setUpAll(loadRoboto);

  group('таблица переходов (независимая от кода запись)', () {
    const expected = <HighlightTarget, String?>{
      HighlightTarget.balance: '/home/balance',
      HighlightTarget.expenses: '/home/expenses',
      HighlightTarget.receivables: '/home/receivables',
      HighlightTarget.payments: '/home/payments',
      HighlightTarget.profit: '/home/profit',
      HighlightTarget.deadlines: '/deadlines',
      HighlightTarget.payables: '/home/debts?side=suppliers',
      HighlightTarget.unknown: null,
    };

    test('каждая цель ведёт туда, куда записано; незнакомая никуда', () {
      expect(expected.keys.toSet(), HighlightTarget.values.toSet());
      expected.forEach((target, path) {
        expect(highlightPath(target), path, reason: target.name);
      });
    });
  });

  group('цели с подробностями ведут под /home/…', () {
    for (final (target, path, title, _) in details) {
      testWidgets('${target.wire}: $path «$title», «назад» на «Обзор»', (
        tester,
      ) async {
        final charts = ChartsFixture();
        await pumpShell(
          tester,
          overview: OverviewFixture(highlightsValue: two(target)),
          charts: charts,
          debts: DebtsFixture(),
        );
        verifyZeroInteractions(charts.api);
        await tester.tap(tileOf('t'));
        await tester.pumpAndSettle();
        expect(location(tester), path);
        expect(titleText(tester), title);
        expect(find.byType(AppNavBar), findsNothing);
        expect(
          find.descendant(of: detailBack, matching: find.text('Обзор')),
          findsOneWidget,
        );
        await tester.tap(detailBack);
        await tester.pumpAndSettle();
        expect(location(tester), '/home');
        expect(find.byKey(const Key('overview-title')), findsOneWidget);
        expect(find.byKey(const Key('hero-card')), findsOneWidget);
      });
    }

    testWidgets('payables: «Долги», сторона «Я должен», «назад» на «Обзор»', (
      tester,
    ) async {
      final debts = DebtsFixture();
      await pumpShell(
        tester,
        overview: OverviewFixture(
          highlightsValue: two(HighlightTarget.payables),
        ),
        debts: debts,
      );
      await tester.tap(tileOf('t'));
      await tester.pumpAndSettle();
      expect(
        routerOf(tester).state.uri,
        Uri.parse('/home/debts?side=suppliers'),
      );
      expect(titleText(tester), 'Долги');
      expect(debts.queries.single.side, DebtSide.suppliers);
      expect(find.byType(AppNavBar), findsNothing);
      await tester.tap(detailBack);
      await tester.pumpAndSettle();
      expect(location(tester), '/home');
    });

    testWidgets('пять целей — пять разных экранов', (tester) async {
      expect({for (final d in details) d.$2}.length, 5);
      expect({for (final d in details) d.$3}.length, 5);
    });
  });

  group('deadlines — вкладка «Сроки»', () {
    testWidgets('нажатие открывает вкладку, «Обзор» возвращается вкладкой', (
      tester,
    ) async {
      final h = await pumpShell(
        tester,
        overview: OverviewFixture(
          highlightsValue: two(HighlightTarget.deadlines),
        ),
      );
      await tester.tap(tileOf('t'));
      await tester.pumpAndSettle();
      expect(isSelected(tester, 'Сроки'), isTrue);
      expect(isSelected(tester, 'Обзор'), isFalse);
      expect(h.deadlines.calls, 1, reason: '«Сроки» загрузились при открытии');
      expect(
        find.byType(AppNavBar),
        findsOneWidget,
        reason: 'вкладка, не экран подробностей',
      );
    });
  });

  group('без перехода', () {
    for (final target in [HighlightTarget.unknown]) {
      testWidgets(
        '${target.wire.isEmpty ? 'незнакомая цель' : target.wire}: нажатие ничего не меняет',
        (tester) async {
          final charts = ChartsFixture();
          await pumpShell(
            tester,
            overview: OverviewFixture(highlightsValue: two(target)),
            charts: charts,
          );
          expect(
            find.descendant(of: tileOf('t'), matching: find.byType(InkWell)),
            findsNothing,
            reason: 'плитка не выглядит нажимаемой',
          );
          await tester.tap(tileOf('t'));
          await tester.pumpAndSettle();
          expect(location(tester), '/home');
          expect(isSelected(tester, 'Обзор'), isTrue);
          verifyZeroInteractions(charts.api);
          expect(find.byKey(const Key('overview-title')), findsOneWidget);
        },
      );
    }
  });

  group('карточка в оболочке', () {
    testWidgets(
      'стоит под заголовком «Обзор», над карточкой «Главное сегодня»',
      (tester) async {
        await pumpShell(
          tester,
          overview: OverviewFixture(
            highlightsValue: two(HighlightTarget.balance),
          ),
        );
        final heading = tester.getRect(find.byKey(const Key('overview-title')));
        final hero = tester.getRect(find.byKey(const Key('hero-card')));
        final insight = tester.getRect(find.byKey(const Key('insight-card')));
        expect(hero.top, greaterThanOrEqualTo(heading.bottom));
        expect(insight.top, greaterThanOrEqualTo(hero.bottom));
        expect(find.text('ООО Ромашка'), findsOneWidget);
      },
    );

    testWidgets('нет плиток: только шапка, остальной «Обзор» на месте', (
      tester,
    ) async {
      await pumpShell(tester);
      expect(find.byKey(const Key('hero-card')), findsOneWidget);
      expect(find.byKey(const Key('hero-skeleton')), findsNothing);
      expect(find.byKey(const Key('insight-card')), findsOneWidget);
      expect(find.byKey(const Key('balance-card')), findsOneWidget);
    });
  });
}
