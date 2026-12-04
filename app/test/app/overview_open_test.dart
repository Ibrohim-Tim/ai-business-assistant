import 'package:app/app/shell.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/format/money.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/charts/bloc/chart_cubit.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:app/features/overview/ui/overview_messages.dart'
    show noDataText;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/charts_fixture.dart';
import '../support/overview_fixture.dart';
import '../support/roboto.dart';
import '../support/wcag.dart';
import '../support/pin_ui.dart';
import '../support/debts_fixture.dart';
import 'shell_test.dart' show maxIosScale, nav, openTab, pumpShell;

// «Обзор» нажимаемый (решение владельца 2026-11-14): карточка «Главное сегодня» ведёт по правилу флага, «Остаток денег» — на
// «Деньги на счёте»; экраны подробностей те же, что в «Графиках», лежат под /home/…; «назад» возвращает на «Обзор» с прежней
// прокруткой. Данные общие с «Графиками», Cubit создаются лениво.

/// Правило → (путь, заголовок экрана, какой запрос ожидается). Записано здесь литералами, независимо от кода.
const rows = <(InsightRule, String, String, String)>[
  (InsightRule.receivableOverdue, '/home/receivables', 'Долги', 'debts'),
  (InsightRule.cashGap30d, '/home/payments', 'Платежи на 30 дней', 'payments'),
  (InsightRule.runway, '/home/balance', 'Деньги на счёте', 'balance'),
  (InsightRule.profitDecline, '/home/profit', 'Прибыль', 'cashflow'),
  (
    InsightRule.categoryChange,
    '/home/expenses',
    'Расходы по статьям',
    'expenses',
  ),
];

const String findingMain = 'Дебитор не платит больше 30 дней.';

InsightCard finding(
  InsightRule rule, {
  List<String> others = const [],
  List<String> notes = const [],
}) => card(
  status: InsightStatus.flag,
  variant: InsightVariant.alert,
  main: findingMain,
  rule: rule,
  others: others,
  notes: notes,
);

final Finder insightCard = find.byKey(const Key('insight-card'));
final Finder balanceCard = find.byKey(const Key('balance-card'));
final Finder chevron = find.byIcon(Icons.chevron_right_rounded);
final Finder detailTitle = find.byKey(const Key('detail-title'));
final Finder detailBack = find.byKey(const Key('detail-back'));

/// Узел, в который склеена вся карточка (подписи значков и текста внутри — его подпись).
Finder merged(Finder card) =>
    find.descendant(of: card, matching: find.byType(MergeSemantics));

/// Кнопки в семантике карточки (виджет `Semantics` с признаком кнопки).
Finder buttons(Finder card) => find.descendant(
  of: card,
  matching: find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.button == true,
  ),
);

GoRouter routerOf(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first));

String location(WidgetTester tester) => routerOf(tester).state.matchedLocation;

String titleText(WidgetTester tester) => tester.widget<Text>(detailTitle).data!;

/// Проверяет, что из пяти метрик запрошены ровно перечисленные (по разу), остальные нет.
void expectChartCalls(
  ChartsFixture f,
  Set<String> asked, {
  int balanceMonths = 6,
}) {
  void check(String name, void Function() ask, void Function() never) =>
      asked.contains(name) ? ask() : never();
  check(
    'balance',
    () => verify(() => f.api.balance(months: balanceMonths)).called(1),
    () => verifyNever(() => f.api.balance(months: any(named: 'months'))),
  );
  check(
    'cashflow',
    () => verify(() => f.api.cashflow(months: 6)).called(1),
    () => verifyNever(() => f.api.cashflow(months: any(named: 'months'))),
  );
  check(
    'expenses',
    () => verify(f.api.expensesByCategory).called(1),
    () => verifyNever(f.api.expensesByCategory),
  );
  check(
    'aging',
    () => verify(f.api.receivablesAging).called(1),
    () => verifyNever(f.api.receivablesAging),
  );
  check(
    'payments',
    () => verify(f.api.payments30d).called(1),
    () => verifyNever(f.api.payments30d),
  );
  verifyNever(f.api.expensesLastMonth);
}

void main() {
  setUpAll(() {
    registerFallbackValue(0);
  });
  setUpAll(loadRoboto);

  group('карточка «Главное сегодня» ведёт по правилу флага', () {
    for (final (rule, path, title, metric) in rows) {
      testWidgets(
        '${rule.wire}: $path «$title», запрос только $metric, «назад» на «Обзор»',
        (tester) async {
          final charts = ChartsFixture();
          await pumpShell(
            tester,
            overview: OverviewFixture(insight: finding(rule)),
            charts: charts,
            debts: DebtsFixture(),
          );
          // «Обзор» сам запросов графиков не делает
          verifyZeroInteractions(charts.api);
          expect(
            find.descendant(of: insightCard, matching: chevron),
            findsOneWidget,
          );

          await tester.tap(insightCard);
          await tester.pumpAndSettle();
          expect(location(tester), path);
          expect(titleText(tester), title);
          expect(find.byType(AppNavBar), findsNothing);
          expect(
            find.byKey(const Key('overview-title')),
            findsNothing,
            reason: 'экран подробностей поверх «Обзора»',
          );
          // создаётся и грузится только нужный Cubit, один запрос
          expectChartCalls(charts, {metric});

          // подпись возврата — «Обзор», не «Графики»
          expect(
            find.descendant(of: detailBack, matching: find.text('Обзор')),
            findsOneWidget,
          );
          expect(
            find.descendant(of: detailBack, matching: find.text('Графики')),
            findsNothing,
          );

          await tester.tap(detailBack);
          await tester.pumpAndSettle();
          expect(location(tester), '/home');
          expect(find.byKey(const Key('overview-title')), findsOneWidget);
          expect(find.byType(AppNavBar), findsOneWidget);
          // возврат запросов не добавляет, «Обзор» заново не грузится
          verifyNoMoreInteractions(charts.api);
        },
      );
    }

    testWidgets('все пять правил ведут на пять разных экранов', (tester) async {
      expect({for (final r in rows) r.$2}.length, 5);
      expect({for (final r in rows) r.$3}.length, 5);
    });
  });

  group('без нажатия', () {
    final cases = <String, InsightCard>{
      'спокойно (всё в порядке) даже с правилом от сервера': card(
        rule: InsightRule.runway,
      ),
      'сезонное предупреждение (прогноз)': finding(InsightRule.seasonalOutlook),
      'неизвестное правило': finding(InsightRule.unknown),
      'проверено не всё, без правила': card(
        status: InsightStatus.inconclusive,
        variant: InsightVariant.info,
        main: 'Из проверенного тревожного нет.',
      ),
      'данных ещё нет': card(
        status: InsightStatus.noData,
        variant: InsightVariant.info,
        rule: InsightRule.runway,
      ),
    };
    for (final entry in cases.entries) {
      testWidgets(entry.key, (tester) async {
        final handle = tester.ensureSemantics();
        final charts = ChartsFixture();
        await pumpShell(
          tester,
          overview: OverviewFixture(insight: entry.value),
          charts: charts,
        );
        final target = entry.value.showsAsEmpty
            ? find.text(noDataText)
            : insightCard;
        expect(
          find.descendant(of: find.byType(Scaffold).first, matching: chevron),
          findsOneWidget,
          reason: 'шеврон только у остатка денег',
        );
        expect(
          find.descendant(of: insightCard, matching: chevron),
          findsNothing,
        );
        if (!entry.value.showsAsEmpty) {
          expect(buttons(insightCard), findsNothing);
          expect(
            find.descendant(of: insightCard, matching: find.byType(InkWell)),
            findsNothing,
          );
        }
        await tester.tap(target.first);
        await tester.pumpAndSettle();
        expect(location(tester), '/home');
        verifyZeroInteractions(charts.api);
        handle.dispose();
      });
    }

    testWidgets(
      '«Также отмечено», оговорки и «Вы должны»-строки не нажимаются, шеврона у них нет',
      (tester) async {
        final charts = ChartsFixture();
        await pumpShell(
          tester,
          overview: OverviewFixture(
            insight: finding(
              InsightRule.runway,
              others: const ['Первая другая находка.', 'Вторая.'],
              notes: const ['Оговорка.'],
            ),
          ),
          charts: charts,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('others-card')),
            matching: chevron,
          ),
          findsNothing,
        );
        for (final text in ['Первая другая находка.', 'Вторая.', 'Оговорка.']) {
          await tester.tap(find.text(text));
          await tester.pumpAndSettle();
          expect(location(tester), '/home', reason: text);
        }
        verifyZeroInteractions(charts.api);
      },
    );
  });

  group('«Остаток денег» ведёт на «Деньги на счёте»', () {
    testWidgets(
      'нажатие по карточке остатка: /home/balance, один запрос остатка',
      (tester) async {
        final charts = ChartsFixture();
        await pumpShell(tester, charts: charts);
        expect(
          find.descendant(of: balanceCard, matching: chevron),
          findsOneWidget,
        );
        await tester.tap(balanceCard);
        await tester.pumpAndSettle();
        expect(location(tester), '/home/balance');
        expect(titleText(tester), 'Деньги на счёте');
        expectChartCalls(charts, {'balance'});
        await tester.tap(detailBack);
        await tester.pumpAndSettle();
        expect(location(tester), '/home');
      },
    );

    testWidgets('данных нет: карточка остатка без шеврона и без нажатия', (
      tester,
    ) async {
      final charts = ChartsFixture();
      await pumpShell(
        tester,
        overview: OverviewFixture(balanceValue: const BalanceSummary.noData()),
        charts: charts,
      );
      expect(balanceCard, findsNothing);
      await tester.tap(find.text(noDataText).last);
      await tester.pumpAndSettle();
      expect(location(tester), '/home');
      verifyZeroInteractions(charts.api);
    });
  });

  group('карточка целиком: область, семантика, цвета', () {
    for (final scale in [1.0, 2.0, maxIosScale]) {
      testWidgets(
        'карточка находки: кнопка с подсказкой, текст одним абзацем, область не меньше 48 (масштаб $scale)',
        (tester) async {
          final handle = tester.ensureSemantics();
          await pumpShell(
            tester,
            overview: OverviewFixture(insight: finding(InsightRule.runway)),
            textScale: scale,
            size: const Size(402, 2400),
          );
          final data = tester
              .getSemantics(merged(insightCard))
              .getSemanticsData();
          expect(data.flagsCollection.isButton, isTrue);
          expect(buttons(insightCard), findsOneWidget);
          expect(data.hint, 'Открыть подробности');
          expect(
            data.label,
            contains(findingMain),
            reason: 'текст находки в подписи кнопки',
          );
          expect(data.label, contains('Требует внимания'));
          // текст находки — один виджет, одним абзацем
          expect(find.text(findingMain), findsOneWidget);
          // вся площадь карточки нажимается: нажатие в левом верхнем углу тоже открывает
          final rect = tester.getRect(insightCard);
          expect(rect.height >= 48 && rect.width >= 48, isTrue);
          expect(
            tester
                    .getSize(
                      find.descendant(
                        of: insightCard,
                        matching: find.byType(InkWell),
                      ),
                    )
                    .height >=
                48,
            isTrue,
          );
          await tester.tapAt(rect.topLeft + const Offset(8, 8));
          await tester.pumpAndSettle();
          expect(location(tester), '/home/balance');
          handle.dispose();
        },
      );
    }

    testWidgets('карточка остатка: кнопка, подсказка, подпись содержит сумму', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpShell(tester);
      final data = tester.getSemantics(merged(balanceCard)).getSemanticsData();
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.hint, 'Открыть подробности');
      expect(data.label, contains(formatKopecks(150012345)));
      handle.dispose();
    });

    testWidgets(
      'шеврон не читается с экрана и виден: контраст не меньше 3:1 на фоне карточки',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpShell(
          tester,
          overview: OverviewFixture(insight: finding(InsightRule.runway)),
        );
        expect(find.bySemanticsLabel(RegExp('chevron')), findsNothing);
        // фоны, на которых бывает шеврон: тревога (жёлтая), нейтральная (белая) и остаток (белая)
        for (final background in [
          AppColors.alertBackground,
          AppColors.card,
          Colors.white,
        ]) {
          expect(
            wcagContrast(AppColors.accent, background) >= 3.0,
            isTrue,
            reason: '$background',
          );
        }
        handle.dispose();
      },
    );

    testWidgets(
      'информационная карточка (не «спокойно») с правилом тоже нажимается',
      (tester) async {
        await pumpShell(
          tester,
          overview: OverviewFixture(
            insight: card(
              status: InsightStatus.inconclusive,
              variant: InsightVariant.info,
              main: 'Не проверялось: динамика.',
              rule: InsightRule.profitDecline,
            ),
          ),
        );
        await tester.tap(insightCard);
        await tester.pumpAndSettle();
        expect(location(tester), '/home/profit');
      },
    );
  });

  group('«назад»: прокрутка «Обзора» и подпись по префиксу пути', () {
    testWidgets('прокрутка «Обзора» сохраняется', (tester) async {
      await pumpShell(
        tester,
        overview: OverviewFixture(
          insight: finding(
            InsightRule.runway,
            others: const ['А.', 'Б.', 'В.', 'Г.', 'Д.'],
          ),
        ),
        size: const Size(402, 420),
      );
      ScrollPosition position() =>
          tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      position().jumpTo(position().maxScrollExtent);
      await tester.pumpAndSettle();
      final before = position().pixels;
      expect(before, greaterThan(100));
      await tester.tap(balanceCard);
      await tester.pumpAndSettle();
      expect(location(tester), '/home/balance');
      await tester.tap(detailBack);
      await tester.pumpAndSettle();
      expect(position().pixels, before);
    });

    testWidgets(
      'под /home/… подпись «Назад к обзору», под /charts/… «Назад к графикам»',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpShell(tester);
        await tester.tap(balanceCard);
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Назад к обзору'), findsOneWidget);
        expect(find.bySemanticsLabel('Назад к графикам'), findsNothing);
        routerOf(tester).go('/charts/balance');
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Назад к графикам'), findsOneWidget);
        expect(find.bySemanticsLabel('Назад к обзору'), findsNothing);
        expect(
          find.descendant(of: detailBack, matching: find.text('Графики')),
          findsOneWidget,
        );
        handle.dispose();
      },
    );

    testWidgets('прямой переход на /home/payments: «назад» ведёт на «Обзор»', (
      tester,
    ) async {
      await pumpShell(tester);
      routerOf(tester).go('/home/payments');
      await tester.pumpAndSettle();
      expect(titleText(tester), 'Платежи на 30 дней');
      await tester.tap(detailBack);
      await tester.pumpAndSettle();
      expect(location(tester), '/home');
      expect(find.byKey(const Key('overview-title')), findsOneWidget);
    });

    testWidgets('жест «назад» системы возвращает на «Обзор»', (tester) async {
      await pumpShell(tester);
      await tester.tap(balanceCard);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(location(tester), '/home');
      expect(find.byType(AppNavBar), findsOneWidget);
    });
  });

  group('«Прибыль» на вкладке «Графики»', () {
    testWidgets('карточка ведёт на /charts/profit, «назад» на «Графики»', (
      tester,
    ) async {
      final charts = ChartsFixture();
      await pumpShell(tester, charts: charts);
      await openTab(tester, 'Графики');
      clearInteractions(charts.api);
      await tester.scrollUntilVisible(
        find.byKey(const Key('detail-open-profit')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('detail-open-profit'))),
        alignment: 0.2,
        duration: Duration.zero,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('detail-open-profit')));
      await tester.pumpAndSettle();
      expect(location(tester), '/charts/profit');
      expect(titleText(tester), 'Прибыль');
      expect(
        find.descendant(of: detailBack, matching: find.text('Графики')),
        findsOneWidget,
      );
      verifyNoMoreInteractions(charts.api);
      await tester.tap(detailBack);
      await tester.pumpAndSettle();
      expect(location(tester), '/charts');
    });
  });

  group('общие данные и ленивые Cubit', () {
    T read<T extends StateStreamableSource<Object?>>(WidgetTester tester) =>
        tester.element(find.byType(AppShell)).read<T>();

    testWidgets(
      '«Обзор» сам графики не грузит; подробности из «Обзора», затем вкладка «Графики»: остаток один раз, остальные по разу',
      (tester) async {
        final charts = ChartsFixture();
        await pumpShell(
          tester,
          overview: OverviewFixture(insight: finding(InsightRule.runway)),
          charts: charts,
        );
        verifyZeroInteractions(charts.api);
        await tester.tap(insightCard);
        await tester.pumpAndSettle();
        await tester.tap(detailBack);
        await tester.pumpAndSettle();
        await tester.tap(balanceCard);
        await tester.pumpAndSettle();
        await tester.tap(detailBack);
        await tester.pumpAndSettle();
        // дважды открыли остаток: запрос один
        expectChartCalls(charts, {'balance'});
        clearInteractions(charts.api);
        await openTab(tester, 'Графики');
        // остаток уже есть и не грузится заново; четыре остальных — по запросу
        verifyNever(() => charts.api.balance(months: any(named: 'months')));
        verify(() => charts.api.cashflow(months: 6)).called(1);
        verify(charts.api.expensesByCategory).called(1);
        verify(charts.api.receivablesAging).called(1);
        verify(charts.api.payments30d).called(1);
        verifyNoMoreInteractions(charts.api);
      },
    );

    testWidgets(
      'период, выбранный на «Графиках», действует и в подробностях «Обзора»; новых запросов нет',
      (tester) async {
        final charts = ChartsFixture();
        await pumpShell(tester, charts: charts);
        await openTab(tester, 'Графики');
        await tester.tap(find.byKey(const Key('period-12')));
        await tester.pumpAndSettle();
        expect(
          read<ChartCubit<BalanceChart>>(tester),
          isA<ChartCubit<BalanceChart>>(),
        );
        expect((read<ChartCubit<BalanceChart>>(tester)).months, 12);
        clearInteractions(charts.api);
        await openTab(tester, 'Обзор');
        await tester.tap(balanceCard);
        await tester.pumpAndSettle();
        expect((read<ChartCubit<BalanceChart>>(tester)).months, 12);
        verifyNoMoreInteractions(charts.api);
      },
    );

    testWidgets(
      'прошлый месяц расходов создаётся, только когда месяц выбрали',
      (tester) async {
        final charts = ChartsFixture();
        await pumpShell(
          tester,
          overview: OverviewFixture(
            insight: finding(InsightRule.categoryChange),
          ),
          charts: charts,
        );
        await tester.tap(insightCard);
        await tester.pumpAndSettle();
        expect(location(tester), '/home/expenses');
        verifyNever(charts.api.expensesLastMonth);
        await tester.tap(find.byKey(const Key('month-last')));
        await tester.pumpAndSettle();
        verify(charts.api.expensesLastMonth).called(1);
      },
    );

    testWidgets(
      'блокировка: Cubit закрываются, после разблокировки данные грузятся заново',
      (tester) async {
        final f = AuthFixture();
        final charts = ChartsFixture();
        final h = await pumpShell(
          tester,
          authFixture: f,
          charts: charts,
          overview: OverviewFixture(insight: finding(InsightRule.runway)),
        );
        await tester.tap(insightCard);
        await tester.pumpAndSettle();
        final before = read<ChartCubit<BalanceChart>>(tester);
        expect(before.isClosed, isFalse);
        h.auth.onAppPaused();
        f.now = f.now.add(const Duration(minutes: 6));
        f.faceIdReturns([UnlockResult.cancelled, UnlockResult.success]);
        await h.auth.onAppResumed();
        await tester.pumpAndSettle();
        expect(find.text('Введите код'), findsOneWidget);
        expect(
          before.isClosed,
          isTrue,
          reason: 'данные прежней сессии уничтожены',
        );
        expect(detailTitle, findsNothing);
        await tester.tap(faceIdKey);
        await tester.pumpAndSettle();
        expect(location(tester), '/home');
        clearInteractions(charts.api);
        await tester.tap(balanceCard);
        await tester.pumpAndSettle();
        verify(() => charts.api.balance(months: 6)).called(1);
        expect(
          identical(read<ChartCubit<BalanceChart>>(tester), before),
          isFalse,
        );
      },
    );

    testWidgets(
      'выход и вход другого клиента: чужих данных нет, остаток запрашивается заново',
      (tester) async {
        final f = AuthFixture();
        final charts = ChartsFixture();
        final h = await pumpShell(tester, authFixture: f, charts: charts);
        await tester.tap(balanceCard);
        await tester.pumpAndSettle();
        final oldSummary = sampleBalance().summaryText;
        expect(find.text(oldSummary), findsOneWidget);
        final before = read<ChartCubit<BalanceChart>>(tester);
        await h.auth.logout();
        await tester.pumpAndSettle();
        expect(before.isClosed, isTrue);
        expect(find.text(oldSummary), findsNothing);
        expect(find.byType(AppNavBar), findsNothing);
        // входит другой клиент с другим остатком
        final other = sampleBalance(
          values: [90000000, 91000000, 92000000, 93000000, 94000000, 95000000],
          balance: 95000000,
        );
        charts.returnsBalance(
          BalanceChart(
            asOf: other.asOf,
            period: other.period,
            balanceKopecks: other.balanceKopecks,
            dataFrom: other.dataFrom,
            points: other.points,
            summaryText: 'Остаток другого клиента.',
            speechText: other.speechText,
          ),
        );
        await activateFully(
          h.auth,
          code: 'AAAA-BBBB-CCCC',
          deviceLabel: 'тест',
        );
        await tester.pumpAndSettle();
        expect(find.byType(AppNavBar), findsOneWidget);
        await tester.tap(balanceCard);
        await tester.pumpAndSettle();
        expect(find.text(oldSummary), findsNothing);
        expect(find.text('Остаток другого клиента.'), findsOneWidget);
        expect(
          identical(read<ChartCubit<BalanceChart>>(tester), before),
          isFalse,
        );
      },
    );
  });

  group('допустимые пути и закрытие доступа', () {
    testWidgets('неизвестный путь внутри /home уводит на «Обзор»', (
      tester,
    ) async {
      await pumpShell(tester);
      routerOf(tester).go('/home/income');
      await tester.pumpAndSettle();
      expect(location(tester), '/home');
      routerOf(tester).go('/home/balance/x');
      await tester.pumpAndSettle();
      expect(location(tester), '/home');
      expect(find.byType(AppNavBar), findsOneWidget);
    });

    testWidgets(
      'панель вкладок скрыта на всех пяти путях /home/…, на «Обзоре» на месте',
      (tester) async {
        await pumpShell(tester, debts: DebtsFixture());
        expect(nav('Обзор'), findsOneWidget);
        for (final path in [
          '/home/balance',
          '/home/expenses',
          '/home/receivables',
          '/home/payments',
          '/home/profit',
        ]) {
          routerOf(tester).go(path);
          await tester.pumpAndSettle();
          expect(location(tester), path);
          expect(find.byType(AppNavBar), findsNothing, reason: path);
          expect(detailTitle, findsOneWidget, reason: path);
        }
        routerOf(tester).go('/home');
        await tester.pumpAndSettle();
        expect(nav('Обзор'), findsOneWidget);
      },
    );
  });
}
