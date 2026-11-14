import 'package:app/app/theme.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/format/compact_money.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/charts/ui/chart_cards.dart';
import 'package:app/features/charts/ui/chart_colors.dart';
import 'package:app/features/charts/ui/chart_layout.dart'
    show barScaleOf, lineScaleOf;
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/charts_fixture.dart';
import '../../../support/roboto.dart';
import 'charts_screen_test.dart' show card, maxIosScale, pumpCharts;

// Что именно передано в рисование и список из данных карточек: ряды, подписи, цвета, признаки неполного месяца и неизвестной
// суммы. Сами холсты проверены в chart_painters_test.dart.

const String nb = ' ';

T widgetIn<T extends Widget>(WidgetTester tester, String id) =>
    tester.widget<T>(find.descendant(of: card(id), matching: find.byType(T)));

void main() {
  setUpAll(loadRoboto);

  testWidgets(
    'остаток: ряд значений, подписи оси, неполный последний месяц, единица по самому большому значению',
    (tester) async {
      await pumpCharts(tester, ChartsFixture());
      final line = widgetIn<LineChartView>(tester, 'balance');
      expect(line.values, [
        240000000,
        210000000,
        190000000,
        170000000,
        150000000,
        152948200,
      ]);
      expect(line.labels, ['Апр', 'Май', 'Июн', 'Июл', 'Авг', 'Сен']);
      expect(line.partialLast, isTrue);
      expect(line.showEndValues, isFalse);
      expect(lineScaleOf(line.values).unit, AxisUnit.millions);
    },
  );

  testWidgets('остаток за целый месяц: последняя точка не помечена неполной', (
    tester,
  ) async {
    await pumpCharts(
      tester,
      ChartsFixture()..returnsBalance(sampleBalance(partialLast: false)),
    );
    expect(widgetIn<LineChartView>(tester, 'balance').partialLast, isFalse);
  });

  testWidgets('остаток: небольшие значения — единица рубли', (tester) async {
    await pumpCharts(
      tester,
      ChartsFixture()..returnsBalance(
        sampleBalance(values: [50000, 60000, 70000, 80000], balance: 80000),
      ),
    );
    expect(
      lineScaleOf(widgetIn<LineChartView>(tester, 'balance').values).unit,
      AxisUnit.rubles,
    );
  });

  testWidgets('остаток: сотни тысяч рублей — единица тысячи', (tester) async {
    await pumpCharts(
      tester,
      ChartsFixture()..returnsBalance(
        sampleBalance(
          values: [50000000, 60000000, 70000000, 80000000],
          balance: 80000000,
        ),
      ),
    );
    expect(
      lineScaleOf(widgetIn<LineChartView>(tester, 'balance').values).unit,
      AxisUnit.thousands,
    );
  });

  testWidgets(
    'остаток есть в ряду, а суммы на as_of нет: только текст сервера, без исключения',
    (tester) async {
      await pumpCharts(
        tester,
        ChartsFixture()..returnsBalance(sampleBalance(balance: null)),
      );
      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: card('balance'),
          matching: find.byType(LineChartView),
        ),
        findsNothing,
      );
      expect(find.text(sampleBalance().summaryText), findsOneWidget);
    },
  );

  testWidgets(
    'доходы и расходы: в группе сначала доходы, потом расходы; цвета в том же порядке; неполный месяц только последний',
    (tester) async {
      await pumpCharts(tester, ChartsFixture());
      final bars = widgetIn<BarChartView>(tester, 'income-expenses');
      expect(bars.colors, [ChartColors.income, ChartColors.expense]);
      expect(bars.groups.length, 6);
      expect(bars.groups.first.values, [250000000, 210000000]);
      expect(bars.groups.last.values, [250000000, 224158600]);
      expect(
        [for (final g in bars.groups) g.partial],
        [false, false, false, false, false, true],
      );
      expect(
        [for (final g in bars.groups) g.label],
        ['Апр', 'Май', 'Июн', 'Июл', 'Авг', 'Сен'],
      );
      expect(bars.showValues, isFalse);
      expect(
        barScaleOf([for (final g in bars.groups) g.values]).unit,
        AxisUnit.millions,
      );
    },
  );

  testWidgets(
    'месяц без данных в потоке: группа без столбцов (значения null), а не нулевые',
    (tester) async {
      final c = sampleCashflow();
      final withGap = CashflowChart(
        asOf: c.asOf,
        period: c.period,
        dataFrom: c.dataFrom,
        points: [
          const CashflowPoint(
            key: '2026-03',
            label: 'Мар',
            partial: false,
            incomeKopecks: null,
            expenseKopecks: null,
            profitKopecks: null,
          ),
          ...c.points,
        ],
        summaryText: c.summaryText,
        speechText: c.speechText,
      );
      await pumpCharts(tester, ChartsFixture()..returnsCashflow(withGap));
      final bars = widgetIn<BarChartView>(tester, 'income-expenses');
      expect(bars.groups.first.values, [null, null]);
      final profit = widgetIn<LineChartView>(tester, 'profit');
      expect(profit.values.first, isNull);
    },
  );

  testWidgets(
    'прибыль: линия прибыли (а не доходов), значения первой и последней точки подписаны, единица тысячи',
    (tester) async {
      await pumpCharts(tester, ChartsFixture());
      final line = widgetIn<LineChartView>(tester, 'profit');
      expect(line.values, [
        40000000,
        39400000,
        37700000,
        37300000,
        33904800,
        25841400,
      ]);
      expect(line.showEndValues, isTrue);
      expect(line.partialLast, isTrue);
      expect(
        lineScaleOf(line.values, zeroBased: true).unit,
        AxisUnit.thousands,
      );
      expect(
        find.descendant(of: card('profit'), matching: find.text('тыс.$nb₽')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'прибыль: крупное число — последний месяц со значениями, а не просто последний (месяц без данных в конце)',
    (tester) async {
      final c = sampleCashflow();
      final tail = CashflowChart(
        asOf: c.asOf,
        period: c.period,
        dataFrom: c.dataFrom,
        points: [
          ...c.points,
          const CashflowPoint(
            key: '2026-10',
            label: 'Окт',
            partial: false,
            incomeKopecks: null,
            expenseKopecks: null,
            profitKopecks: null,
          ),
        ],
        summaryText: c.summaryText,
        speechText: c.speechText,
      );
      await pumpCharts(tester, ChartsFixture()..returnsCashflow(tail));
      expect(
        find.descendant(
          of: card('profit'),
          matching: find.text('258${nb}414$nb₽'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('убыток: число с настоящим минусом и без «Нет данных»', (
    tester,
  ) async {
    final c = sampleCashflow();
    final loss = CashflowChart(
      asOf: c.asOf,
      period: c.period,
      dataFrom: c.dataFrom,
      points: [
        for (final p in c.points)
          CashflowPoint(
            key: p.key,
            label: p.label,
            partial: p.partial,
            incomeKopecks: 100000,
            expenseKopecks: 130000,
            profitKopecks: -30000,
          ),
      ],
      summaryText: c.summaryText,
      speechText: c.speechText,
    );
    await pumpCharts(tester, ChartsFixture()..returnsCashflow(loss));
    expect(
      find.descendant(of: card('profit'), matching: find.text('−300$nb₽')),
      findsOneWidget,
    );
  });

  testWidgets(
    'платежи: подписи недель «29.09», «6.10»…, сумма недели, пунктир «?» только у недели со сроком без суммы',
    (tester) async {
      await pumpCharts(tester, ChartsFixture());
      final bars = widgetIn<BarChartView>(tester, 'payments');
      expect(
        [for (final g in bars.groups) g.label],
        ['29.09', '6.10', '13.10', '20.10', '27.10'],
      );
      expect(
        [for (final g in bars.groups) g.values.single],
        [38000000, 9500000, 12000000, 21000000, 34400000],
      );
      expect(
        [for (final g in bars.groups) g.unknownAbove],
        [false, false, false, true, false],
      );
      expect([for (final g in bars.groups) g.partial], everyElement(isFalse));
      expect(bars.colors, [ChartColors.payment]);
      expect(bars.showValues, isTrue);
      expect(
        barScaleOf([for (final g in bars.groups) g.values]).unit,
        AxisUnit.thousands,
      );
    },
  );

  testWidgets('платежи без сроков без суммы: ни одного пунктира', (
    tester,
  ) async {
    await pumpCharts(
      tester,
      ChartsFixture()..returnsPayments(samplePayments(unknownInWeek3: 0)),
    );
    expect([
      for (final g in widgetIn<BarChartView>(tester, 'payments').groups)
        g.unknownAbove,
    ], everyElement(isFalse));
  });

  testWidgets(
    'полоса статей: доли пропорциональны суммам, цвета по порядку статей, у свёртки серый',
    (tester) async {
      await pumpCharts(tester, ChartsFixture());
      final bar = widgetIn<SegmentedBar>(tester, 'expenses');
      final amounts = [
        108000000,
        52000000,
        24000000,
        24000000,
        12000000,
        4158600,
      ];
      expect(bar.segments.length, amounts.length);
      final total = amounts.fold<int>(0, (a, b) => a + b);
      for (var i = 0; i < amounts.length; i++) {
        expect(
          bar.segments[i].flex,
          closeTo(amounts[i] * 1000 / total, 1),
          reason: 'статья $i',
        );
      }
      expect(bar.segments[0].color, ChartColors.categories[0]);
      expect(bar.segments[1].color, ChartColors.categories[1]);
      expect(bar.segments.last.color, ChartColors.otherCategory);
      expect(bar.segments.every((s) => s.flex >= 1), isTrue);
    },
  );

  testWidgets('статья с нулевой суммой в полосу не попадает', (tester) async {
    final e = sampleExpenses();
    ExpenseItem item(String name, int amount) => ExpenseItem(
      category: name,
      other: false,
      count: 1,
      amountKopecks: amount,
      shareBps: 0,
      previousAmountKopecks: 0,
      changeKopecks: 0,
      changeBps: null,
    );
    final chart = ExpensesChart(
      asOf: e.asOf,
      period: e.period,
      dataFrom: e.dataFrom,
      totalKopecks: 150,
      items: [item('Большая', 100), item('Нулевая', 0), item('Малая', 50)],
      summaryText: e.summaryText,
      speechText: e.speechText,
    );
    await pumpCharts(tester, ChartsFixture()..returnsExpenses(chart));
    final bar = widgetIn<SegmentedBar>(tester, 'expenses');
    expect(bar.segments.length, 2);
    expect(bar.segments[0].color, ChartColors.categories[0]);
    expect(bar.segments[1].color, ChartColors.categories[2]);
  });

  testWidgets(
    'остаток неизвестен, а точки есть: только текст сервера, без «0 ₽» и графика',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: BalanceCardBody(chart: sampleBalance(balance: null)),
          ),
        ),
      );
      expect(find.byType(LineChartView), findsNothing);
      expect(find.text(sampleBalance().summaryText), findsOneWidget);
      expect(find.textContaining('0 ₽'), findsNothing);
    },
  );

  testWidgets('платежи списком: неделя от первого до последнего дня', (
    tester,
  ) async {
    await pumpCharts(tester, ChartsFixture(), scale: maxIosScale);
    await tester.scrollUntilVisible(
      card('payments'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    for (final w in samplePayments().weeks) {
      expect(
        find.text('${formatDayMonth(w.from)} — ${formatDayMonth(w.to)}'),
        findsOneWidget,
        reason: '${w.from}',
      );
    }
  });

  testWidgets('полоса: тонкая рамка цветом контура', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: const Scaffold(
          body: SegmentedBar(
            segments: [BarSegment(1, Colors.red), BarSegment(2, Colors.blue)],
          ),
        ),
      ),
    );
    final box = tester.widget<Container>(
      find.descendant(
        of: find.byType(SegmentedBar),
        matching: find.byType(Container),
      ),
    );
    final decoration = box.decoration! as BoxDecoration;
    expect(decoration.border, Border.all(color: ChartColors.outline));
  });

  testWidgets('строка легенды: название слева, сумма у правого края', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: const Scaffold(
          body: SizedBox(
            width: 300,
            child: LegendRow(
              color: Colors.red,
              label: 'Аренда',
              value: '1 000 ₽',
            ),
          ),
        ),
      ),
    );
    final value = tester.getRect(find.text('1 000 ₽'));
    final rowRight = tester.getRect(find.byType(LegendRow)).right;
    expect(value.right, closeTo(rowRight, 0.5));
    expect(tester.getRect(find.text('Аренда')).left < 40, isTrue);
  });

  testWidgets('очень малая статья остаётся видимой долей (не меньше 1)', (
    tester,
  ) async {
    final e = sampleExpenses();
    ExpenseItem item(String name, int amount) => ExpenseItem(
      category: name,
      other: false,
      count: 1,
      amountKopecks: amount,
      shareBps: 0,
      previousAmountKopecks: 0,
      changeKopecks: 0,
      changeBps: null,
    );
    final tiny = ExpensesChart(
      asOf: e.asOf,
      period: e.period,
      dataFrom: e.dataFrom,
      totalKopecks: 1000000001,
      items: [item('Большая', 1000000000), item('Крошечная', 1)],
      summaryText: e.summaryText,
      speechText: e.speechText,
    );
    await pumpCharts(tester, ChartsFixture()..returnsExpenses(tiny));
    final bar = widgetIn<SegmentedBar>(tester, 'expenses');
    expect(bar.segments.last.flex, 1);
    expect(bar.segments.first.flex, 1000);
  });

  testWidgets(
    'полоса долгов: только непустые корзины, цвет по ключу корзины, в порядке сервера',
    (tester) async {
      await pumpCharts(tester, ChartsFixture());
      final bar = widgetIn<SegmentedBar>(tester, 'receivables');
      expect(
        [for (final s in bar.segments) s.color],
        [
          ChartColors.aging['current'],
          ChartColors.aging['overdue_1_30'],
          ChartColors.aging['overdue_31_60'],
          ChartColors.aging['overdue_60_plus'],
        ],
      );
      // доли: 880 / 185 / 95 / 640 тыс. из 1 800 тыс.
      final flex = [for (final s in bar.segments) s.flex];
      expect(flex[0], closeTo(880000 * 1000 / 1800000, 1));
      expect(flex[3], closeTo(640000 * 1000 / 1800000, 1));
    },
  );

  testWidgets(
    'перерисовка при новых данных: после «12 мес» линия рисует новый ряд',
    (tester) async {
      final f = ChartsFixture();
      await pumpCharts(tester, f);
      final before = tester.renderObject<RenderBox>(
        find
            .descendant(of: card('balance'), matching: find.byType(CustomPaint))
            .first,
      );
      expect(before.size.width, greaterThan(0));
      f.returnsBalance(sampleBalance(values: [100000, 110000, 120000]));
      await tester.tap(find.byKey(const Key('period-12')));
      await tester.pumpAndSettle();
      expect(widgetIn<LineChartView>(tester, 'balance').values, [
        100000,
        110000,
        120000,
      ]);
    },
  );
}
