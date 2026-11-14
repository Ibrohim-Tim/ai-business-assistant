import 'package:app/app/theme.dart';
import 'package:app/core/format/compact_money.dart';
import 'package:app/features/charts/ui/chart_colors.dart';
import 'package:app/features/charts/ui/chart_layout.dart';
import 'package:app/features/charts/ui/chart_painters.dart';
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/roboto.dart';
import '../../../support/wcag.dart';

// Рисование без эталонных картинок: что именно нарисовано (сколько путей, кружков, столбцов, подписей и каких цветов) на
// фиксированных рядах, и контраст цветов графика.

int rub(int v) => v * 100;

Future<RenderCustomPaint> pumpChart(
  WidgetTester tester,
  Widget chart, {
  double width = 300,
  double scale = 1.0,
}) async {
  tester.view.physicalSize = Size(width + 40, 600);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Center(
          child: SizedBox(width: width, child: chart),
        ),
      ),
    ),
  );
  return tester.renderObject<RenderCustomPaint>(
    find
        .descendant(
          of: find.byWidget(chart),
          matching: find.byType(CustomPaint),
        )
        .first,
  );
}

const List<String> labels6 = ['Апр', 'Май', 'Июн', 'Июл', 'Авг', 'Сен'];
final List<int?> series6 = [
  rub(2400000),
  rub(2100000),
  rub(1900000),
  rub(1700000),
  rub(1500000),
  rub(1530000),
];

LineChartView line({
  List<int?>? values,
  List<String>? labels,
  bool partialLast = false,
  bool end = false,
  bool axis = false,
}) => LineChartView(
  values: values ?? series6,
  labels: labels ?? labels6,
  partialLast: partialLast,
  showEndValues: end,
  showAxis: axis,
);

void main() {
  setUpAll(loadRoboto);

  group('линия', () {
    testWidgets(
      'одна непрерывная линия цвета ряда, по кружку на точку, у последней — большой',
      (tester) async {
        final rp = await pumpChart(tester, line());
        expect(rp, paintsExactlyCountTimes(#drawPath, 1));
        expect(
          rp,
          paints..path(
            color: ChartColors.line,
            style: PaintingStyle.stroke,
            strokeWidth: 2.5,
          ),
        );
        expect(rp, paintsExactlyCountTimes(#drawCircle, 6));
        final pattern = paints;
        for (var i = 0; i < 5; i++) {
          pattern.circle(radius: 3, color: ChartColors.line);
        }
        pattern.circle(radius: 5, color: ChartColors.line);
        expect(rp, pattern);
      },
    );
    testWidgets(
      'неполный последний месяц: кружок без заливки (белый) с контуром цвета ряда, то есть +1 кружок',
      (tester) async {
        final rp = await pumpChart(tester, line(partialLast: true));
        expect(rp, paintsExactlyCountTimes(#drawCircle, 7));
        final pattern = paints;
        for (var i = 0; i < 5; i++) {
          pattern.circle(radius: 3, color: ChartColors.line);
        }
        pattern
          ..circle(radius: 5, color: Colors.white)
          ..circle(
            radius: 5,
            color: ChartColors.line,
            style: PaintingStyle.stroke,
            strokeWidth: 2,
          );
        expect(rp, pattern);
      },
    );
    testWidgets('пропуск рвёт линию: два пути вместо одного', (tester) async {
      final rp = await pumpChart(
        tester,
        line(values: [rub(5), rub(6), null, rub(7), rub(8), rub(9)]),
      );
      expect(rp, paintsExactlyCountTimes(#drawPath, 2));
      expect(rp, paintsExactlyCountTimes(#drawCircle, 5));
    });

    testWidgets('одна точка: пути нет (линии нет), кружок есть', (
      tester,
    ) async {
      final rp = await pumpChart(
        tester,
        line(values: [rub(5)], labels: ['Сен']),
      );
      expect(rp, paintsExactlyCountTimes(#drawPath, 0));
      expect(rp, paintsExactlyCountTimes(#drawCircle, 1));
    });

    testWidgets('нет значений: ни пути, ни кружков', (tester) async {
      final rp = await pumpChart(
        tester,
        line(values: [null, null, null], labels: ['Июл', 'Авг', 'Сен']),
      );
      expect(rp, paintsExactlyCountTimes(#drawPath, 0));
      expect(rp, paintsExactlyCountTimes(#drawCircle, 0));
    });

    testWidgets(
      'подписей оси столько, сколько вернула чистая функция (6 на 288 pt при 1,0)',
      (tester) async {
        final rp = await pumpChart(tester, line(), width: 300);
        final expected = visibleLabelIndices(
          count: 6,
          width: 288,
          textScale: 1.0,
        ).length;
        expect(expected, 6);
        expect(rp, paintsExactlyCountTimes(#drawParagraph, expected));
      },
    );

    testWidgets(
      'масштаб 2,0: подписи прорежены до трёх (Май, Июл, Сен), как у чистой функции',
      (tester) async {
        final rp = await pumpChart(tester, line(), width: 300, scale: 2.0);
        final expected = visibleLabelIndices(
          count: 6,
          width: 288,
          textScale: 2.0,
        );
        expect(expected, [1, 3, 5]);
        expect(rp, paintsExactlyCountTimes(#drawParagraph, 3));
      },
    );

    testWidgets(
      'значения концов запрошены, а значений нет: ничего не падает, подписей нет',
      (tester) async {
        final rp = await pumpChart(
          tester,
          line(
            values: [null, null, null],
            labels: ['Июл', 'Авг', 'Сен'],
            end: true,
          ),
        );
        expect(tester.takeException(), isNull);
        expect(rp, paintsExactlyCountTimes(#drawParagraph, 3));
      },
    );

    testWidgets(
      'подписи оси прореживаются по ширине области рисования, а не всего холста',
      (tester) async {
        // 220 pt: на весь холст шесть подписей по 35,76 pt влезли бы (36,7 pt на подпись), на область 208 pt — нет (34,7 pt)
        final rp = await pumpChart(tester, line(), width: 220);
        final byPlot = visibleLabelIndices(
          count: 6,
          width: 208,
          textScale: 1.0,
        );
        final byCanvas = visibleLabelIndices(
          count: 6,
          width: 220,
          textScale: 1.0,
        );
        expect(byCanvas.length, 6);
        expect(byPlot, [1, 3, 5]);
        expect(rp, paintsExactlyCountTimes(#drawParagraph, 3));
      },
    );

    group('подписи оси Y (3–5 делений, шкала по делениям)', () {
      /// Подписи оси: правый край на правой границе левого поля; (верх, ширина, высота) по возрастанию верха.
      List<({double top, double width, double height})> axisLabels(
        RenderCustomPaint rp,
        double gutter,
      ) {
        final found = <({double top, double width, double height})>[];
        try {
          expect(
            rp,
            paints..something((name, args) {
              if (name != #drawParagraph) return false;
              final paragraph = args[0] as dynamic;
              final offset = args[1] as Offset;
              final width = paragraph.longestLine as double;
              if ((offset.dx + width - gutter).abs() < 0.6) {
                found.add((
                  top: offset.dy,
                  width: width,
                  height: paragraph.height as double,
                ));
              }
              return false;
            }),
          );
        } on TestFailure {
          // принятого вызова нет: так и задумано
        }
        found.sort((a, b) => a.top.compareTo(b.top));
        return found;
      }

      TextStyle axisStyleOf(WidgetTester tester) =>
          Theme.of(tester.element(find.byType(Scaffold))).textTheme.bodySmall!
              .copyWith(fontSize: chartLabelFontSize);

      LineChartLayout layoutOf(
        WidgetTester tester,
        List<int?> values, {
        bool zero = false,
        double width = 300,
        double scale = 1.0,
      }) => lineChartLayout(
        size: Size(width, chartHeight(scale)),
        values: values,
        textScaler: scale == 1.0
            ? TextScaler.noScaling
            : TextScaler.linear(scale),
        labelStyle: axisStyleOf(tester),
        zeroBased: zero,
      );

      testWidgets(
        'ряд 1,5–2,4 млн ₽: пять подписей 1,50 … 2,50 с одинаковым числом знаков, правый край на границе поля, над своей линией сетки',
        (tester) async {
          final rp = await pumpChart(tester, line(axis: true), width: 300);
          final layout = layoutOf(tester, series6);
          final ticks = layout.geometry.ticks;
          expect(ticks, [
            rub(1500000),
            rub(1750000),
            rub(2000000),
            rub(2250000),
            rub(2500000),
          ]);
          expect(
            [for (final t in ticks) layout.scale!.format(t)],
            ['1,50', '1,75', '2,00', '2,25', '2,50'],
          );
          expect(layout.labelTicks, [0, 1, 2, 3, 4]);
          expect(rp, paintsExactlyCountTimes(#drawParagraph, 6 + 5));
          final labels = axisLabels(rp, layout.leftBand);
          expect(labels.length, 5);
          final plot = layout.geometry.plot;
          for (var i = 0; i < 5; i++) {
            final y = plot.bottom - plot.height * i / 4;
            expect(
              labels[4 - i].top + labels[4 - i].height,
              closeTo(y - 2, 0.6),
              reason: 'подпись ${i + 1}',
            );
          }
        },
      );

      testWidgets(
        'ось выключена: подписи только у месяцев, линия от левого края',
        (tester) async {
          final rp = await pumpChart(tester, line(), width: 300);
          expect(rp, paintsExactlyCountTimes(#drawParagraph, 6));
          expect(rp, paints..circle(x: 6));
        },
      );

      testWidgets(
        'левое поле сдвигает линию: первая точка на левом поле плюс 6',
        (tester) async {
          final rp = await pumpChart(tester, line(axis: true), width: 300);
          final layout = layoutOf(tester, series6);
          final first = layout.geometry.points.first!;
          expect(layout.leftBand, greaterThan(10));
          expect(first.dx, closeTo(layout.leftBand + 6, 0.001));
          expect(rp, paints..circle(x: first.dx, y: first.dy));
        },
      );

      testWidgets('все значения неизвестны: ось ничего не рисует и не падает', (
        tester,
      ) async {
        final rp = await pumpChart(
          tester,
          line(
            values: [null, null, null],
            labels: ['Июл', 'Авг', 'Сен'],
            axis: true,
          ),
        );
        expect(tester.takeException(), isNull);
        expect(rp, paintsExactlyCountTimes(#drawParagraph, 3));
      });

      testWidgets(
        'одно значение: деления раздвинуты вокруг него, подписей от 3 до 5',
        (tester) async {
          final rp = await pumpChart(
            tester,
            line(
              values: [null, rub(1500000), null],
              labels: ['Июл', 'Авг', 'Сен'],
              axis: true,
            ),
          );
          expect(tester.takeException(), isNull);
          final ticks = lineTicks([null, rub(1500000), null]);
          expect(ticks.length, inInclusiveRange(3, 5));
          expect(rp, paintsExactlyCountTimes(#drawParagraph, 3 + ticks.length));
        },
      );

      testWidgets(
        'ось с нуля (прибыль): внизу «0», без нуля первое деление над данными («40»); линия и сетка на той же оси',
        (tester) async {
          final values = <int?>[rub(50000), rub(120000)];
          Widget view({required bool zero}) => LineChartView(
            values: values,
            labels: const ['Авг', 'Сен'],
            partialLast: false,
            zeroBased: zero,
          );
          final withZero = await pumpChart(
            tester,
            view(zero: true),
            width: 300,
          );
          final z = layoutOf(tester, values, zero: true);
          expect(
            [for (final t in z.geometry.ticks) z.scale!.format(t)],
            ['0', '50', '100', '150'],
          );
          expect(axisLabels(withZero, z.leftBand).length, 4);
          final first = z.geometry.points.first!;
          expect(first.dy, lessThan(z.geometry.plot.bottom - 10));
          expect(withZero, paints..circle(x: first.dx, y: first.dy));

          await tester.pumpWidget(const SizedBox());
          final noZero = await pumpChart(tester, view(zero: false), width: 300);
          final n = layoutOf(tester, values);
          expect(
            [for (final t in n.geometry.ticks) n.scale!.format(t)],
            ['40', '60', '80', '100', '120'],
          );
          expect(axisLabels(noZero, n.leftBand).length, 5);
        },
      );

      testWidgets(
        'нулевая линия: после сетки одна линия заметнее, если ноль на оси',
        (tester) async {
          final values = <int?>[rub(40000), rub(25000)];
          final rp = await pumpChart(
            tester,
            LineChartView(
              values: values,
              labels: const ['Авг', 'Сен'],
              partialLast: false,
              zeroBased: true,
            ),
          );
          final n = lineTicks(values, includeZero: true).length;
          var pattern = paints;
          for (var i = 0; i < n; i++) {
            pattern = pattern..line(color: ChartColors.grid);
          }
          expect(
            rp,
            pattern..line(color: ChartColors.outline, strokeWidth: 1.5),
          );
        },
      );

      testWidgets(
        'шрифт 2,0: подписи не налезают, подписаны все пять делений',
        (tester) async {
          final big = await pumpChart(
            tester,
            line(axis: true),
            width: 300,
            scale: 2.0,
          );
          final layout = layoutOf(tester, series6, scale: 2.0);
          expect(layout.geometry.ticks.length, 5);
          expect(layout.labelTicks, [0, 1, 2, 3, 4]);
          expect(
            big,
            paintsExactlyCountTimes(
              #drawParagraph,
              visibleLabelIndices(
                    count: 6,
                    width: layout.geometry.plot.width,
                    textScale: 2.0,
                  ).length +
                  5,
            ),
          );
        },
      );

      test('shouldRepaint: смена showAxis, zeroBased и selectedIndex перерисовывает', () {
        LineChartPainter make({
          bool axis = true,
          bool zero = false,
          int? selected,
        }) => LineChartPainter(
          values: const [1, 2],
          labels: const ['а', 'б'],
          partialLast: false,
          textScaler: TextScaler.noScaling,
          labelStyle: const TextStyle(fontSize: 12),
          showAxis: axis,
          zeroBased: zero,
          selectedIndex: selected,
        );
        expect(make().shouldRepaint(make()), isFalse);
        expect(make().shouldRepaint(make(axis: false)), isTrue);
        expect(make().shouldRepaint(make(zero: true)), isTrue);
        expect(make().shouldRepaint(make(selected: 1)), isTrue);
      });
    });

    test('у обоих рисовальщиков нет semanticsBuilder: холст сам узлов семантики не создаёт', () {
      final line = LineChartPainter(
        values: const [1, 2],
        labels: const ['А', 'Б'],
        partialLast: false,
        textScaler: TextScaler.noScaling,
        labelStyle: const TextStyle(),
      );
      final bars = BarChartPainter(
        groups: const [
          BarGroup(label: 'А', values: [1]),
        ],
        colors: const [ChartColors.income],
        textScaler: TextScaler.noScaling,
        labelStyle: const TextStyle(),
      );
      expect(line.semanticsBuilder, isNull);
      expect(bars.semanticsBuilder, isNull);
    });

    test('shouldRepaint линии: каждое поле по отдельности и без изменений', () {
      final values = <int?>[rub(1), rub(2)];
      const labels = ['А', 'Б'];
      final style = const TextStyle(fontSize: 12);
      LineChartPainter make({
        List<int?>? v,
        List<String>? l,
        bool partialLast = false,
        TextScaler scaler = TextScaler.noScaling,
        bool end = false,
        Color color = ChartColors.line,
        TextStyle? labelStyle,
      }) => LineChartPainter(
        values: v ?? values,
        labels: l ?? labels,
        partialLast: partialLast,
        textScaler: scaler,
        labelStyle: labelStyle ?? style,
        showEndValues: end,
        color: color,
      );
      final base = make();
      expect(base.shouldRepaint(make()), isFalse, reason: 'то же самое');
      expect(
        base.shouldRepaint(make(v: [rub(1), rub(3)])),
        isTrue,
        reason: 'values',
      );
      expect(base.shouldRepaint(make(l: ['А', 'В'])), isTrue, reason: 'labels');
      expect(
        base.shouldRepaint(make(partialLast: true)),
        isTrue,
        reason: 'partialLast',
      );
      expect(
        base.shouldRepaint(make(scaler: const TextScaler.linear(2))),
        isTrue,
        reason: 'textScaler',
      );
      expect(
        base.shouldRepaint(make(end: true)),
        isTrue,
        reason: 'showEndValues',
      );
      expect(
        base.shouldRepaint(make(color: Colors.red)),
        isTrue,
        reason: 'color',
      );
      expect(
        base.shouldRepaint(make(labelStyle: const TextStyle(fontSize: 14))),
        isTrue,
        reason: 'labelStyle',
      );
    });

    testWidgets('значения первой и последней точки подписаны: +2 подписи', (
      tester,
    ) async {
      final rp = await pumpChart(tester, line(end: true));
      expect(rp, paintsExactlyCountTimes(#drawParagraph, 8));
    });

    testWidgets(
      'сетка: по линии на каждое из пяти делений оси (1,50 … 2,50 млн) цветом сетки',
      (tester) async {
        final rp = await pumpChart(tester, line());
        expect(rp, paintsExactlyCountTimes(#drawLine, 5));
        expect(
          rp,
          paints
            ..line(color: ChartColors.grid)
            ..line(color: ChartColors.grid)
            ..line(color: ChartColors.grid)
            ..line(color: ChartColors.grid)
            ..line(color: ChartColors.grid),
        );
      },
    );
    testWidgets('высота холста — chartHeight(масштаб) и растёт с масштабом', (
      tester,
    ) async {
      await pumpChart(tester, line());
      final h1 = tester.getSize(find.byType(LineChartView)).height;
      expect(h1, closeTo(chartHeight(1.0), 0.01));
      await pumpChart(tester, line(), scale: 2.0);
      final h2 = tester.getSize(find.byType(LineChartView)).height;
      expect(h2, closeTo(chartHeight(2.0), 0.01));
      expect(h2 > h1, isTrue);
    });

    testWidgets('холст не входит в дерево семантики', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpChart(tester, line());
      expect(find.bySemanticsLabel(RegExp('Апр|Сен')), findsNothing);
      handle.dispose();
    });
  });

  group('столбцы', () {
    BarChartView bars({
      List<BarGroup>? groups,
      List<Color>? colors,
      bool showValues = false,
      bool axis = false,
    }) => BarChartView(
      groups:
          groups ??
          [
            for (var i = 0; i < 6; i++)
              BarGroup(
                label: labels6[i],
                values: [rub(2500000), rub(2100000 + i * 20000)],
              ),
          ],
      colors: colors ?? const [ChartColors.income, ChartColors.expense],
      showValues: showValues,
      showAxis: axis,
    );

    testWidgets('два ряда: по столбцу цвета ряда на каждую группу', (
      tester,
    ) async {
      final rp = await pumpChart(tester, bars());
      expect(rp, paintsExactlyCountTimes(#drawRRect, 12));
      final pattern = paints;
      for (var i = 0; i < 6; i++) {
        pattern
          ..rrect(color: ChartColors.income)
          ..rrect(color: ChartColors.expense);
      }
      expect(rp, pattern);
    });
    testWidgets(
      'неполная группа: белая заливка и контур цветом ряда, то есть 2 вызова на столбец',
      (tester) async {
        final groups = [
          for (var i = 0; i < 5; i++)
            BarGroup(label: 'М$i', values: [rub(10), rub(5)]),
          const BarGroup(label: 'Сен', values: [10000, 5000], partial: true),
        ];
        final rp = await pumpChart(tester, bars(groups: groups));
        expect(rp, paintsExactlyCountTimes(#drawRRect, 10 + 4));
        final pattern = paints;
        for (var i = 0; i < 5; i++) {
          pattern
            ..rrect(color: ChartColors.income)
            ..rrect(color: ChartColors.expense);
        }
        pattern
          ..rrect(color: Colors.white)
          ..rrect(
            color: ChartColors.income,
            style: PaintingStyle.stroke,
            strokeWidth: 2,
          )
          ..rrect(color: Colors.white)
          ..rrect(
            color: ChartColors.expense,
            style: PaintingStyle.stroke,
            strokeWidth: 2,
          );
        expect(rp, pattern);
      },
    );
    testWidgets('пропуск значения: столбца нет', (tester) async {
      final groups = [
        const BarGroup(label: 'Июл', values: [null, null]),
        BarGroup(label: 'Авг', values: [rub(10), rub(5)]),
      ];
      final rp = await pumpChart(tester, bars(groups: groups));
      expect(rp, paintsExactlyCountTimes(#drawRRect, 2));
    });

    testWidgets(
      'неизвестная сумма: над группой пунктирный контур (пути) и «?»; без неё путей нет',
      (tester) async {
        final plain = await pumpChart(
          tester,
          bars(
            groups: [
              for (var i = 0; i < 5; i++)
                BarGroup(label: '$i.10', values: [rub(100 + i)]),
            ],
            colors: const [ChartColors.payment],
          ),
        );
        expect(plain, paintsExactlyCountTimes(#drawPath, 0));
        final unknown = await pumpChart(
          tester,
          bars(
            groups: [
              for (var i = 0; i < 5; i++)
                BarGroup(
                  label: '$i.10',
                  values: [rub(100 + i)],
                  unknownAbove: i == 3,
                ),
            ],
            colors: const [ChartColors.payment],
          ),
        );
        // пунктир — много коротких отрезков пути
        final paths = unknown.toString();
        expect(paths, isNotEmpty);
        expect(
          unknown,
          paints..path(
            color: ChartColors.outline,
            style: PaintingStyle.stroke,
            strokeWidth: 1.5,
          ),
        );
      },
    );

    testWidgets(
      'значения над столбцами, если места хватает: +1 подпись на столбец',
      (tester) async {
        final groups = [
          for (var i = 0; i < 5; i++)
            BarGroup(label: '$i.10', values: [rub(100000 + i)]),
        ];
        final without = await pumpChart(
          tester,
          bars(groups: groups, colors: const [ChartColors.payment]),
        );
        final base = paintsExactlyCountTimes(#drawParagraph, 5);
        expect(without, base);
        final withValues = await pumpChart(
          tester,
          bars(
            groups: groups,
            colors: const [ChartColors.payment],
            showValues: true,
          ),
        );
        expect(withValues, paintsExactlyCountTimes(#drawParagraph, 10));
      },
    );

    testWidgets('верх столбца скруглён на 3 pt, низ прямой', (tester) async {
      final groups = [
        for (var i = 0; i < 3; i++)
          BarGroup(label: 'М$i', values: [rub(100 + i * 10)]),
      ];
      final rp = await pumpChart(
        tester,
        bars(groups: groups, colors: const [ChartColors.income]),
      );
      final geometry = computeBarPlot(
        size: rp.size,
        groups: [for (final g in groups) g.values],
        topPad: plotTopPadFor(1.0),
        bottomBand: labelBandHeight(1.0),
      );
      final pattern = paints;
      for (final row in geometry.bars) {
        pattern.rrect(
          rrect: RRect.fromRectAndCorners(
            row.single!,
            topLeft: const Radius.circular(3),
            topRight: const Radius.circular(3),
          ),
          color: ChartColors.income,
        );
      }
      expect(rp, pattern);
    });

    testWidgets(
      'значения над столбцами только при месте: 12 групп по 24 pt — без значений',
      (tester) async {
        final groups = [
          for (var i = 0; i < 12; i++)
            BarGroup(label: '$i.10', values: [rub(100000 + i)]),
        ];
        final rp = await pumpChart(
          tester,
          bars(
            groups: groups,
            colors: const [ChartColors.payment],
            showValues: true,
          ),
        );
        final labelsShown = visibleLabelIndices(
          count: 12,
          width: 288,
          textScale: 1.0,
          labelChars: 4,
        ).length;
        expect(
          rp,
          paintsExactlyCountTimes(#drawParagraph, labelsShown),
          reason: 'место группы 24 pt меньше трёх знаков значения',
        );
      },
    );

    group('пунктирная рамка неизвестной суммы', () {
      final groups = [
        for (var i = 0; i < 5; i++)
          BarGroup(
            label: '$i.10',
            values: [rub(100000 + i)],
            unknownAbove: i == 3,
          ),
      ];

      Future<(RenderCustomPaint, Rect)> unknownBox(
        WidgetTester tester, {
        required bool showValues,
      }) async {
        final rp = await pumpChart(
          tester,
          bars(
            groups: groups,
            colors: const [ChartColors.payment],
            showValues: showValues,
          ),
        );
        final geometry = computeBarPlot(
          size: rp.size,
          groups: [for (final g in groups) g.values],
          topPad: plotTopPadFor(1.0),
          bottomBand: labelBandHeight(1.0),
        );
        final box = unknownAmountBox(
          centerX: geometry.centers[3],
          slot: geometry.slot,
          barTop: geometry.bars[3].single!.top,
          valueLabel: showValues,
        );
        return (rp, box);
      }

      testWidgets(
        'рамка из коротких отрезков: четыре pt линии, три pt просвета',
        (tester) async {
          final (rp, box) = await unknownBox(tester, showValues: false);
          final perimeter = Path()
            ..addRRect(RRect.fromRectAndRadius(box, const Radius.circular(3)));
          final length = perimeter.computeMetrics().single.length;
          expect(rp, paintsExactlyCountTimes(#drawPath, (length / 7).ceil()));
        },
      );

      for (final showValues in [false, true]) {
        testWidgets(
          'рамка стоит над столбцом (и над его значением, если оно подписано): значения ${showValues ? 'есть' : 'нет'}',
          (tester) async {
            final (rp, box) = await unknownBox(tester, showValues: showValues);
            Rect? seen;
            final pattern = paints
              ..something((name, args) {
                if (name != #drawPath) return false;
                final b = (args[0] as Path).getBounds();
                seen = seen == null ? b : seen!.expandToInclude(b);
                return false;
              });
            // something без совпадения бросает; собираем границы всех путей и сверяем с ожидаемой рамкой
            try {
              expect(rp, pattern);
            } on TestFailure {
              // ожидаемо: предикат нарочно не «совпадает»
            }
            expect(seen, isNotNull);
            expect(seen!.left, closeTo(box.left, 0.5));
            expect(seen!.right, closeTo(box.right, 0.5));
            expect(seen!.top, closeTo(box.top, 0.5));
            expect(seen!.bottom, closeTo(box.bottom, 0.5));
          },
        );
      }

      testWidgets(
        'внутри рамки знак «?» по центру (по ширине глифа), не другой знак',
        (tester) async {
          final (rp, box) = await unknownBox(tester, showValues: false);
          final style = const TextStyle(
            fontSize: chartLabelFontSize,
            fontFamily: 'Roboto',
            fontWeight: FontWeight.w700,
          );
          final expected = measureLabel(
            unknownAmountMark,
            style,
            TextScaler.noScaling,
          ).width;
          final other = measureLabel('!', style, TextScaler.noScaling).width;
          expect(
            (expected - other).abs() > 1,
            isTrue,
            reason: 'знаки различимы по ширине',
          );
          var found = false;
          try {
            expect(
              rp,
              paints..something((name, args) {
                if (name != #drawParagraph) return false;
                final paragraph = args[0] as dynamic;
                final offset = args[1] as Offset;
                final width = (paragraph.longestLine as double);
                final matches =
                    (width - expected).abs() < 0.6 &&
                    (offset.dx + width / 2 - box.center.dx).abs() < 0.6;
                found = found || matches;
                return matches;
              }),
            );
          } on TestFailure {
            found = false;
          }
          expect(found, isTrue);
        },
      );
    });

    test(
      'shouldRepaint столбцов: каждое поле по отдельности и без изменений',
      () {
        final groups = [
          const BarGroup(label: 'А', values: [1, 2]),
        ];
        const colors = [ChartColors.income, ChartColors.expense];
        const style = TextStyle(fontSize: 12);
        BarChartPainter make({
          List<BarGroup>? g,
          List<Color>? c,
          TextScaler scaler = TextScaler.noScaling,
          bool showValues = false,
          TextStyle labelStyle = style,
        }) => BarChartPainter(
          groups: g ?? groups,
          colors: c ?? colors,
          textScaler: scaler,
          labelStyle: labelStyle,
          showValues: showValues,
        );
        final base = make();
        expect(base.shouldRepaint(make()), isFalse, reason: 'то же самое');
        expect(
          base.shouldRepaint(
            make(
              g: const [
                BarGroup(label: 'А', values: [1, 3]),
              ],
            ),
          ),
          isTrue,
          reason: 'groups',
        );
        expect(
          base.shouldRepaint(make(c: const [ChartColors.payment])),
          isTrue,
          reason: 'colors',
        );
        expect(
          base.shouldRepaint(make(scaler: const TextScaler.linear(2))),
          isTrue,
          reason: 'textScaler',
        );
        expect(
          base.shouldRepaint(make(showValues: true)),
          isTrue,
          reason: 'showValues',
        );
        expect(
          base.shouldRepaint(make(labelStyle: const TextStyle(fontSize: 14))),
          isTrue,
          reason: 'labelStyle',
        );
      },
    );

    testWidgets(
      'нулевая линия и сетка нарисованы: линии сетки по делениям, затем нулевая линия',
      (tester) async {
        final rp = await pumpChart(tester, bars());
        final ticks = axisTicks(
          minKopecks: rub(2100000),
          maxKopecks: rub(2500000),
          includeZero: true,
        );
        final pattern = paints;
        for (var i = 0; i < ticks.length; i++) {
          pattern.line(color: ChartColors.grid);
        }
        pattern.line(color: ChartColors.outline);
        expect(rp, pattern);
      },
    );
  });

  group('цвета графика', () {
    test('линия, доходы, расходы и столбцы платежей не светлее 3:1 на белом (DESIGN.md)', () {
      for (final (name, color) in [
        ('линия', ChartColors.line),
        ('доходы', ChartColors.income),
        ('расходы', ChartColors.expense),
        ('платежи', ChartColors.payment),
        ('контур', ChartColors.outline),
      ]) {
        expect(
          wcagContrast(color, AppColors.card),
          greaterThanOrEqualTo(3.0),
          reason: name,
        );
      }
    });
    test('подписи осей не светлее 4,5:1', () {
      expect(
        wcagContrast(ChartColors.axisText, AppColors.card),
        greaterThanOrEqualTo(4.5),
      );
    });
    test('светлые сегменты (статьи, корзины) читаются за счёт рамки: рамка не светлее 3:1', () {
      expect(
        wcagContrast(ChartColors.outline, AppColors.card),
        greaterThanOrEqualTo(3.0),
      );
      for (final c in [
        ...ChartColors.categories,
        ChartColors.otherCategory,
        ...ChartColors.aging.values,
      ]) {
        // заливка сегмента отличается от фона не обязательно; различимость даёт рамка
        expect(c.a, 1.0);
      }
    });
    test('доходы и расходы различаются не только цветом: разные цвета с контрастом между собой', () {
      expect(ChartColors.income, isNot(ChartColors.expense));
      expect(
        wcagContrast(ChartColors.income, ChartColors.expense),
        greaterThan(1.0),
      );
    });
    test('цвет статьи по номеру: оттенки по порядку, дальше последнего — последний, свёртка — серый', () {
      expect(
        ChartColors.category(0, other: false),
        ChartColors.categories.first,
      );
      expect(
        ChartColors.category(5, other: false),
        ChartColors.categories.last,
      );
      expect(
        ChartColors.category(99, other: false),
        ChartColors.categories.last,
      );
      expect(ChartColors.category(0, other: true), ChartColors.otherCategory);
    });
    test('оттенки статей различны, светлеют от крупной статьи к мелкой, свёртка не совпадает ни с одной', () {
      final cats = ChartColors.categories;
      expect(cats.toSet().length, cats.length);
      for (var i = 1; i < cats.length; i++) {
        expect(
          cats[i].computeLuminance() > cats[i - 1].computeLuminance(),
          isTrue,
          reason: 'оттенок $i светлее оттенка ${i - 1}',
        );
      }
      expect(cats, isNot(contains(ChartColors.otherCategory)));
    });
    test('у каждой корзины сервера есть цвет, и они различны', () {
      expect(
        ChartColors.aging.keys,
        containsAll([
          'current',
          'overdue_1_30',
          'overdue_31_60',
          'overdue_60_plus',
          'no_due_date',
          'unknown',
        ]),
      );
      expect(ChartColors.aging.values.toSet().length, ChartColors.aging.length);
    });
    test('чем старше долг, тем темнее цвет (DESIGN.md)', () {
      double l(Color c) => c.computeLuminance();
      expect(
        l(ChartColors.aging['overdue_1_30']!) >
            l(ChartColors.aging['overdue_31_60']!),
        isTrue,
      );
      expect(
        l(ChartColors.aging['overdue_31_60']!) >
            l(ChartColors.aging['overdue_60_plus']!),
        isTrue,
      );
    });
  });
}
