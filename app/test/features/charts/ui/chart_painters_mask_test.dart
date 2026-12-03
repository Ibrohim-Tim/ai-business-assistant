import 'package:app/app/masked_text.dart' show AmountMaskScope;
import 'package:app/app/theme.dart';
import 'package:app/features/charts/ui/chart_colors.dart';
import 'package:app/features/charts/ui/chart_painters.dart';
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/roboto.dart';

// «Скрывать суммы» у графиков: подписи денежных значений рисует сам painter (текст на холсте), обход экранов их не видит. Проверка по
// числу нарисованных подписей: с настройкой остаются только подписи месяцев.

int rub(int v) => v * 100;

const List<String> months = ['Апр', 'Май', 'Июн', 'Июл', 'Авг', 'Сен'];
final List<int?> series = [
  rub(2400000),
  rub(2100000),
  rub(1900000),
  rub(1700000),
  rub(1500000),
  rub(1530000),
];

Future<int> paragraphs(
  WidgetTester tester,
  Widget chart, {
  required bool hidden,
}) async {
  tester.view.physicalSize = const Size(340, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: AmountMaskScope(
        hidden: hidden,
        child: Scaffold(
          body: Center(child: SizedBox(width: 300, child: chart)),
        ),
      ),
    ),
  );
  final render = tester.renderObject<RenderCustomPaint>(
    find
        .descendant(
          of: find.byWidget(chart),
          matching: find.byType(CustomPaint),
        )
        .first,
  );
  final ctx = TestRecordingPaintingContext(TestRecordingCanvas());
  render.paint(ctx, Offset.zero);
  return (ctx.canvas as TestRecordingCanvas).invocations
      .where((i) => i.invocation.memberName == #drawParagraph)
      .length;
}

LineChartView line({bool axis = true, bool end = true}) => LineChartView(
  values: series,
  labels: months,
  partialLast: false,
  showEndValues: end,
  showAxis: axis,
);

BarChartView bars({bool axis = true, bool values = true}) => BarChartView(
  groups: [
    for (var i = 0; i < 6; i++)
      BarGroup(
        label: months[i],
        values: [rub(2500000), rub(2100000 + i * 20000)],
      ),
  ],
  colors: const [ChartColors.income, ChartColors.expense],
  showValues: values,
  showAxis: axis,
);

void main() {
  setUpAll(loadRoboto);

  group('линия', () {
    testWidgets('без настройки: деления оси и значения концов нарисованы', (
      tester,
    ) async {
      final all = await paragraphs(tester, line(), hidden: false);
      final monthsOnly = await paragraphs(
        tester,
        line(axis: false, end: false),
        hidden: false,
      );
      expect(all, greaterThan(monthsOnly));
    });

    testWidgets('с настройкой остаются только подписи месяцев', (tester) async {
      final monthsOnly = await paragraphs(
        tester,
        line(axis: false, end: false),
        hidden: false,
      );
      final hidden = await paragraphs(tester, line(), hidden: true);
      expect(hidden, monthsOnly);
      expect(monthsOnly, greaterThan(0));
    });
  });

  group('столбцы', () {
    testWidgets(
      'без настройки: деления оси и значения над столбцами нарисованы',
      (tester) async {
        final all = await paragraphs(tester, bars(), hidden: false);
        final labelsOnly = await paragraphs(
          tester,
          bars(axis: false, values: false),
          hidden: false,
        );
        expect(all, greaterThan(labelsOnly));
      },
    );

    testWidgets('с настройкой подписи денег не рисуются', (tester) async {
      final labelsOnly = await paragraphs(
        tester,
        bars(axis: false, values: false),
        hidden: false,
      );
      final hidden = await paragraphs(tester, bars(), hidden: true);
      expect(hidden, labelsOnly);
    });
  });

  test('painter перерисовывается при смене настройки', () {
    LineChartPainter l(bool h) => LineChartPainter(
      values: series,
      labels: months,
      partialLast: false,
      textScaler: TextScaler.noScaling,
      labelStyle: const TextStyle(),
      palette: ChartPalette.light,
      hideAmounts: h,
    );
    BarChartPainter b(bool h) => BarChartPainter(
      groups: const [],
      colors: const [],
      textScaler: TextScaler.noScaling,
      labelStyle: const TextStyle(),
      palette: ChartPalette.light,
      hideAmounts: h,
    );
    expect(l(true).shouldRepaint(l(false)), isTrue);
    expect(l(true).shouldRepaint(l(true)), isFalse);
    expect(b(true).shouldRepaint(b(false)), isTrue);
    expect(b(false).shouldRepaint(b(false)), isFalse);
  });
}
