import 'dart:ui';

import 'package:app/core/format/compact_money.dart' show axisIsTruncated;
import 'package:app/features/charts/ui/chart_layout.dart';
import 'package:flutter_test/flutter_test.dart';

// Чистые функции раскладки: график или список, подписи осей, высоты, координаты точек и столбцов на фиксированных рядах.
// Ожидания посчитаны здесь вручную.

int rub(int v) => v * 100;

void main() {
  group('choosePresentation (ширина колонки, масштаб шрифта, число точек)', () {
    ChartPresentation pick(
      double width,
      double scale,
      int points, {
      int chars = 4,
    }) => choosePresentation(
      width: width,
      textScale: scale,
      points: points,
      labelChars: chars,
    );

    test('обычный шрифт: 6 и 12 точек на 254 и 370 pt — график', () {
      for (final w in [254.0, 288.0, 370.0]) {
        for (final n in [3, 6, 12]) {
          expect(pick(w, 1.0, n), ChartPresentation.chart, reason: '$w × $n');
        }
      }
    });

    test('меньше двух точек — список (линии нет)', () {
      expect(pick(370, 1.0, 1), ChartPresentation.valueList);
      expect(pick(370, 1.0, 0), ChartPresentation.valueList);
      expect(pick(370, 1.0, 2), ChartPresentation.chart);
    });

    test(
      'масштаб 2,0 — график, если подписи после прореживания помещаются',
      () {
        expect(pick(254, 2.0, 6), ChartPresentation.chart);
        expect(pick(370, 2.0, 12), ChartPresentation.chart);
      },
    );

    test('граница масштаба: ровно 2,5 — график, выше (3,12) — список', () {
      expect(pick(370, 2.5, 6), ChartPresentation.chart);
      expect(pick(370, 2.5001, 6), ChartPresentation.valueList);
      expect(pick(370, 3.1176, 6), ChartPresentation.valueList);
      expect(pick(370, 3.1176, 3), ChartPresentation.valueList);
    });

    test('точки ближе 6 pt — список; ровно 6 pt — график', () {
      expect(pick(59, 1.0, 10), ChartPresentation.valueList); // 5,9 pt
      expect(pick(60, 1.0, 10), ChartPresentation.chart); // 6,0 pt
    });

    test('после прореживания меньше двух подписей — список (узкая колонка, крупный шрифт)', () {
      expect(pick(90, 2.4, 6), ChartPresentation.valueList);
      expect(pick(150, 1.0, 12, chars: 20), ChartPresentation.valueList);
    });

    test('длинные подписи (5 знаков, «29.09») на 5 столбцах', () {
      expect(pick(254, 1.0, 5, chars: 5), ChartPresentation.chart);
    });
  });

  group('visibleLabelIndices: каждая k-я с конца, последняя всегда', () {
    List<int> idx(int count, double width, double scale, {int chars = 4}) =>
        visibleLabelIndices(
          count: count,
          width: width,
          textScale: scale,
          labelChars: chars,
        );

    test('места хватает — все подписи', () {
      expect(idx(6, 288, 1.0), [0, 1, 2, 3, 4, 5]);
    });
    test('12 точек на 288: шаг 2, последняя показана', () {
      expect(idx(12, 288, 1.0), [1, 3, 5, 7, 9, 11]);
    });
    test('масштаб 2,0: 6 точек на 288 — шаг 2: 1, 3, 5', () {
      expect(idx(6, 288, 2.0), [1, 3, 5]);
    });
    test('12 точек на 288 при масштабе 2,0 — шаг 3: 2, 5, 8, 11', () {
      expect(idx(12, 288, 2.0), [2, 5, 8, 11]);
    });
    test('последняя подпись есть при любом шаге', () {
      for (final n in [3, 5, 6, 7, 12]) {
        for (final s in [1.0, 2.0, 2.5]) {
          final r = idx(n, 254, s);
          expect(r.last, n - 1, reason: '$n @ $s');
        }
      }
    });
    test('одна точка — одна подпись при любой ширине и масштабе (опора choosePresentation для points == 1)', () {
      for (final width in [10.0, 100.0, 400.0]) {
        for (final scale in [1.0, 2.0, 3.12]) {
          expect(
            visibleLabelIndices(count: 1, width: width, textScale: scale),
            [0],
            reason: '$width × $scale',
          );
        }
      }
    });
    test('пусто и нулевая ширина — пустой список', () {
      expect(idx(0, 288, 1.0), isEmpty);
      expect(idx(6, 0, 1.0), isEmpty);
    });
    test(
      'подписи не слипаются: расстояние между ними не меньше ширины подписи',
      () {
        for (final s in [1.0, 2.0]) {
          final r = idx(12, 288, s);
          final slot = 288 / 12;
          final labelWidth = estimatedLabelWidth(s);
          for (var i = 1; i < r.length; i++) {
            expect(
              (r[i] - r[i - 1]) * slot >= labelWidth,
              isTrue,
              reason: '$s: ${r[i - 1]}→${r[i]}',
            );
          }
        }
      },
    );
  });

  group('unknownAmountBox: пунктирная рамка «?» над группой', () {
    test('ширина — 80% места группы, но не больше 30 pt; высота 22', () {
      final narrow = unknownAmountBox(
        centerX: 50,
        slot: 20,
        barTop: 100,
        valueLabel: false,
      );
      expect(narrow.width, closeTo(16, 0.001));
      expect(narrow.height, 22);
      final wide = unknownAmountBox(
        centerX: 50,
        slot: 90,
        barTop: 100,
        valueLabel: false,
      );
      expect(wide.width, 30);
      expect(wide.center.dx, 50);
    });
    test('над столбцом: центр на 18 pt выше его верха; над подписью значения — на 34 pt', () {
      final plain = unknownAmountBox(
        centerX: 50,
        slot: 60,
        barTop: 100,
        valueLabel: false,
      );
      expect(plain.center.dy, 82);
      final withValue = unknownAmountBox(
        centerX: 50,
        slot: 60,
        barTop: 100,
        valueLabel: true,
      );
      expect(withValue.center.dy, 66);
    });
    test('не выше верхнего края холста: центр не выше 11 pt', () {
      final box = unknownAmountBox(
        centerX: 50,
        slot: 60,
        barTop: 20,
        valueLabel: true,
      );
      expect(box.center.dy, 11);
      expect(box.top, 0);
    });
  });

  group('высоты', () {
    test('estimatedLabelWidth: 4 знака при 1,0 — 4·0,62·12 + 6', () {
      expect(estimatedLabelWidth(1.0), closeTo(4 * 0.62 * 12 + 6, 0.001));
      expect(estimatedLabelWidth(2.0), closeTo(4 * 0.62 * 24 + 6, 0.001));
      expect(
        estimatedLabelWidth(1.0, chars: 5),
        closeTo(5 * 0.62 * 12 + 6, 0.001),
      );
    });
    test('область рисования растёт с масштабом до 2,0 и дальше не растёт', () {
      expect(plotHeight(1.0), 140);
      expect(plotHeight(1.5), 155);
      expect(plotHeight(2.0), 170);
      expect(plotHeight(3.1176), 170);
      expect(plotHeight(0.8), 140, reason: 'меньше 1,0 не уменьшается');
    });
    test('полоса подписей и верхнее поле растут вместе с шрифтом', () {
      expect(labelBandHeight(1.0), closeTo(12 * 1.25 + 8, 0.001));
      expect(labelBandHeight(2.0), closeTo(12 * 2 * 1.25 + 8, 0.001));
      expect(plotTopPadFor(1.0), closeTo(8 + 12 * 1.25, 0.001));
      expect(plotTopPadFor(2.0), closeTo(8 + 12 * 2 * 1.25, 0.001));
    });
    test('полная высота — сумма трёх частей', () {
      for (final s in [1.0, 2.0, 2.5]) {
        expect(
          chartHeight(s),
          closeTo(plotTopPadFor(s) + plotHeight(s) + labelBandHeight(s), 0.001),
        );
      }
    });
  });

  group('computeLinePlot: фиксированный ряд 1,5…2,4 млн ₽', () {
    // область 300×200, поле сверху 20, полоса подписей 30 → plot: x 6…294, y 20…170
    final values = [rub(2400000), rub(2100000), rub(1800000), rub(1500000)];
    final plot = computeLinePlot(
      size: const Size(300, 200),
      values: values,
      topPad: 20,
      bottomBand: 30,
    );

    test('область рисования', () {
      expect(plot.plot, const Rect.fromLTRB(6, 20, 294, 170));
    });
    test('деления оси: пять с шагом 0,25 млн ₽ от 1,5 до 2,5', () {
      expect(plot.ticks, [
        rub(1500000),
        rub(1750000),
        rub(2000000),
        rub(2250000),
        rub(2500000),
      ]);
    });
    test('точки: по x поровну на четыре, по y по шкале 1,5…2,5', () {
      expect(plot.points.length, 4);
      expect(plot.points[0]!.dx, closeTo(6, 0.001));
      expect(plot.points[1]!.dx, closeTo(6 + 288 / 3, 0.001));
      expect(plot.points[3]!.dx, closeTo(294, 0.001));
      // 2,4 млн: 0,9 от шкалы → y = 170 − 150·0,9 = 35; 1,5 млн — на нижней линии
      expect(plot.points[0]!.dy, closeTo(35, 0.001));
      expect(plot.points[1]!.dy, closeTo(170 - 150 * 0.6, 0.001));
      expect(plot.points[3]!.dy, closeTo(170, 0.001));
    });
    test('ряд убывает — y возрастает (вниз по экрану)', () {
      final ys = [for (final p in plot.points) p!.dy];
      for (var i = 1; i < ys.length; i++) {
        expect(ys[i] > ys[i - 1], isTrue);
      }
    });
    test('пропуск значения — null на своём месте, линия рвётся', () {
      final gap = computeLinePlot(
        size: const Size(300, 200),
        values: [rub(100), null, rub(300)],
        topPad: 20,
        bottomBand: 30,
      );
      expect(gap.points[1], isNull);
      expect(gap.points[0], isNotNull);
      expect(gap.points[2], isNotNull);
      expect(gap.points[1] == null, isTrue);
    });
    test('круглые деления оси: примерно три (100…160 ₽ — через 20 ₽)', () {
      final p = computeLinePlot(
        size: const Size(300, 200),
        values: [rub(100), rub(160)],
        topPad: 20,
        bottomBand: 30,
      );
      expect(p.ticks, [rub(100), rub(120), rub(140), rub(160)]);
    });
    test('одна точка — по центру области', () {
      final one = computeLinePlot(
        size: const Size(300, 200),
        values: [rub(100)],
        topPad: 20,
        bottomBand: 30,
      );
      expect(one.points.single!.dx, closeTo(150, 0.001));
    });
    test('все значения равны — линия посередине, а не на краю', () {
      final flat = computeLinePlot(
        size: const Size(300, 200),
        values: [rub(500), rub(500), rub(500)],
        topPad: 20,
        bottomBand: 30,
      );
      final ys = {for (final p in flat.points) p!.dy};
      expect(ys.length, 1);
      expect(ys.single > 20 && ys.single < 170, isTrue);
    });
    test('нет значений — делений нет, точки null', () {
      final none = computeLinePlot(
        size: const Size(300, 200),
        values: [null, null],
        topPad: 20,
        bottomBand: 30,
      );
      expect(none.ticks, isEmpty);
      expect(none.points, [null, null]);
    });
    test('отступ слева (под подписи оси) сдвигает область', () {
      final left = computeLinePlot(
        size: const Size(300, 200),
        values: values,
        topPad: 20,
        bottomBand: 30,
        leftBand: 40,
      );
      expect(left.plot.left, 46);
      expect(left.points.first!.dx, closeTo(46, 0.001));
    });
    test('отрицательные значения: ряд ниже нуля внутри оси', () {
      final neg = computeLinePlot(
        size: const Size(300, 200),
        values: [-rub(300), rub(100)],
        topPad: 20,
        bottomBand: 30,
      );
      expect(neg.ticks.first <= -rub(300), isTrue);
      expect(neg.ticks.last >= rub(100), isTrue);
      expect(neg.points[0]!.dy > neg.points[1]!.dy, isTrue);
    });
    test('крошечная область не даёт отрицательных размеров', () {
      final tiny = computeLinePlot(
        size: const Size(4, 10),
        values: [rub(1), rub(2)],
        topPad: 20,
        bottomBand: 30,
      );
      expect(tiny.plot.width >= 0 && tiny.plot.height >= 0, isTrue);
    });
  });

  group('computeBarPlot: два ряда столбцов, фиксированный набор', () {
    // 3 группы по два столбца: доходы 100/200/300 тыс., расходы 50/100/150 тыс.; область 300×200, поле 20, подписи 30
    final groups = [
      [rub(100000), rub(50000)],
      [rub(200000), rub(100000)],
      [rub(300000), rub(150000)],
    ];
    final plot = computeBarPlot(
      size: const Size(300, 200),
      groups: groups,
      topPad: 20,
      bottomBand: 30,
    );

    test('область и нулевая линия', () {
      expect(plot.plot, const Rect.fromLTRB(6, 20, 294, 170));
      expect(plot.ticks.first, 0);
      expect(plot.ticks.last >= rub(300000), isTrue);
    });
    test('места групп поровну, центры в серединах', () {
      expect(plot.slot, closeTo(96, 0.001));
      expect(plot.centers, [
        closeTo(54, 0.001),
        closeTo(150, 0.001),
        closeTo(246, 0.001),
      ]);
    });
    test('столбцы стоят на нулевой линии, выше у больших значений', () {
      for (final g in plot.bars) {
        for (final r in g) {
          expect(r!.bottom, closeTo(170, 0.001));
          expect(r.height > 0, isTrue);
        }
      }
      expect(plot.bars[2][0]!.height > plot.bars[0][0]!.height, isTrue);
      expect(
        plot.bars[0][0]!.height > plot.bars[0][1]!.height,
        isTrue,
        reason: 'доходы выше расходов',
      );
    });
    test(
      'высоты пропорциональны значениям: 300 тыс. ровно втрое больше 100 тыс.',
      () {
        expect(
          plot.bars[2][0]!.height,
          closeTo(plot.bars[0][0]!.height * 3, 0.01),
        );
      },
    );
    test(
      'внутри группы доходы слева, расходы справа, столбцы не пересекаются',
      () {
        for (final g in plot.bars) {
          expect(g[0]!.right <= g[1]!.left, isTrue);
        }
      },
    );
    test('ширина столбца от 6 до 28 и группа симметрична вокруг центра', () {
      for (var i = 0; i < 3; i++) {
        final w = plot.bars[i][0]!.width;
        expect(w >= 6 && w <= 28, isTrue);
        final left = plot.bars[i][0]!.left;
        final right = plot.bars[i][1]!.right;
        expect((left + right) / 2, closeTo(plot.centers[i], 0.001));
      }
    });
    test('пропуск значения — null; нет ни одного значения — ось из нуля, столбцов нет', () {
      final gap = computeBarPlot(
        size: const Size(300, 200),
        groups: [
          [null, null],
          [rub(5), rub(3)],
        ],
        topPad: 20,
        bottomBand: 30,
      );
      expect(gap.bars[0], [null, null]);
      expect(gap.bars[1][0], isNotNull);
      final none = computeBarPlot(
        size: const Size(300, 200),
        groups: [
          [null],
          [null],
        ],
        topPad: 20,
        bottomBand: 30,
      );
      expect(none.ticks, [0]);
    });
    test('один ряд (платежи): 5 столбцов, ширина не больше 28', () {
      final one = computeBarPlot(
        size: const Size(300, 200),
        groups: [
          for (final v in [38, 14, 9, 6, 12]) [rub(v * 10000)],
        ],
        topPad: 20,
        bottomBand: 30,
      );
      expect(one.bars.length, 5);
      expect(one.bars.first.single!.width <= 28, isTrue);
      expect(
        one.bars.first.single!.height > one.bars[2].single!.height,
        isTrue,
      );
    });
    test('12 групп по два столбца на 254 pt: столбцы не уже 6 и в пределах области', () {
      final many = computeBarPlot(
        size: const Size(254, 200),
        groups: [
          for (var i = 0; i < 12; i++) [rub(100000 + i * 1000), rub(90000)],
        ],
        topPad: 20,
        bottomBand: 30,
      );
      for (final g in many.bars) {
        for (final r in g) {
          expect(r!.width >= 6, isTrue);
        }
      }
      expect(many.bars.first.first!.left >= many.plot.left - 0.001, isTrue);
    });
    test('все значения положительные: ось всё равно начинается с нуля', () {
      final p = computeBarPlot(
        size: const Size(300, 200),
        groups: [
          [rub(500000), rub(800000)],
        ],
        topPad: 20,
        bottomBand: 30,
      );
      expect(p.ticks.first, 0);
    });

    test(
      'ширина столбца: 0,72 места группы за вычетом зазоров между рядами',
      () {
        // 10 групп по одному столбцу на 200 pt: место 20 pt → 14,4 pt
        final one = computeBarPlot(
          size: const Size(212, 200),
          groups: [
            for (var i = 0; i < 10; i++) [rub(100 + i)],
          ],
          topPad: 20,
          bottomBand: 30,
        );
        expect(one.slot, closeTo(20, 0.001));
        expect(one.bars[0][0]!.width, closeTo(14.4, 0.001));
        // 3 группы по два столбца: место 30 pt → (21,6 − 2) / 2 = 9,8 pt, между столбцами ровно 2 pt
        final two = computeBarPlot(
          size: const Size(102, 200),
          groups: [
            for (var i = 0; i < 3; i++) [rub(100 + i), rub(50 + i)],
          ],
          topPad: 20,
          bottomBand: 30,
        );
        expect(two.slot, closeTo(30, 0.001));
        expect(two.bars[0][0]!.width, closeTo(9.8, 0.001));
        expect(two.bars[0][1]!.left - two.bars[0][0]!.right, closeTo(2, 0.001));
      },
    );

    test('место группы тесное: столбец не уже 6 pt', () {
      // 20 групп на 100 pt: место 5 pt, 0,72 от него — 3,6 pt, берётся минимум 6
      final tight = computeBarPlot(
        size: const Size(112, 200),
        groups: [
          for (var i = 0; i < 20; i++) [rub(100 + i)],
        ],
        topPad: 20,
        bottomBand: 30,
      );
      expect(tight.slot, closeTo(5, 0.001));
      expect(tight.bars[0][0]!.width, closeTo(6, 0.001));
    });

    test('отрицательное значение уходит под нулевую линию', () {
      final neg = computeBarPlot(
        size: const Size(300, 200),
        groups: [
          [-rub(100)],
          [rub(300)],
        ],
        topPad: 20,
        bottomBand: 30,
      );
      final zeroY = neg.bars[1][0]!.bottom;
      expect(neg.bars[0][0]!.top, closeTo(zeroY, 0.001));
      expect(neg.bars[0][0]!.bottom > zeroY, isTrue);
    });
  });

  group('lineTicks: деления оси линии и ось с нуля (прибыль)', () {
    int rub(int v) => v * 100;

    test('нет значений — делений нет', () {
      expect(lineTicks(const []), isEmpty);
      expect(lineTicks(const [null, null], includeZero: true), isEmpty);
    });

    test('остаток 1,5–2,4 млн ₽ без нуля: деления 1,5 / 2,0 / 2,5 млн, ось усечена', () {
      final ticks = lineTicks([rub(2400000), rub(1500000), null, rub(1530000)]);
      expect([ticks.first, ticks.last], [rub(1500000), rub(2500000)]);
      expect(axisIsTruncated(ticks), isTrue);
    });

    test('с нулём: положительный ряд начинается с нуля и усечения нет', () {
      final ticks = lineTicks([rub(400000), rub(258000)], includeZero: true);
      expect(ticks.first, 0);
      expect(axisIsTruncated(ticks), isFalse);
    });

    test('с нулём: отрицательный ряд (убыток) заканчивается нулём', () {
      final ticks = lineTicks([-rub(200000), -rub(100000)], includeZero: true);
      expect(ticks.last, 0);
      expect(axisIsTruncated(ticks), isFalse);
      // без нуля тот же ряд усечён
      expect(axisIsTruncated(lineTicks([-rub(200000), -rub(100000)])), isTrue);
    });

    test('с нулём: ряд через ноль и нулевая прибыль не усечены', () {
      expect(
        axisIsTruncated(
          lineTicks([-rub(50000), rub(120000)], includeZero: true),
        ),
        isFalse,
      );
      expect(axisIsTruncated(lineTicks([0, 0], includeZero: true)), isFalse);
      expect(
        axisIsTruncated(lineTicks([0, 0])),
        isFalse,
        reason: 'ряд из нулей раздвигается вокруг нуля',
      );
    });

    test('раскладка использует те же деления, что и lineTicks', () {
      final values = <int?>[rub(400000), rub(258000), null];
      final plot = computeLinePlot(
        size: const Size(300, 200),
        values: values,
        topPad: 20,
        bottomBand: 20,
        includeZero: true,
      );
      expect(plot.ticks, lineTicks(values, includeZero: true));
      final noZero = computeLinePlot(
        size: const Size(300, 200),
        values: values,
        topPad: 20,
        bottomBand: 20,
      );
      expect(noZero.ticks, lineTicks(values));
      expect(plot.ticks.first, 0);
      expect(noZero.ticks.first, greaterThan(0));
    });
  });

  group('axisLabelIndices: какие деления подписывать', () {
    test('места хватает: все деления', () {
      expect(axisLabelIndices(count: 5, plotHeight: 140, labelHeight: 15), [
        0,
        1,
        2,
        3,
        4,
      ]);
      expect(axisLabelIndices(count: 3, plotHeight: 140, labelHeight: 15), [
        0,
        1,
        2,
      ]);
    });

    test('граница: расстояние ровно 1,15 высоты подписи — все, чуть меньше — каждое второе от верхнего', () {
      // 4 промежутка по 20 pt = 80; высота подписи 20 / 1,15 = 17,39
      expect(
        axisLabelIndices(count: 5, plotHeight: 80, labelHeight: 80 / 4 / 1.15),
        [0, 1, 2, 3, 4],
      );
      expect(
        axisLabelIndices(
          count: 5,
          plotHeight: 80,
          labelHeight: 80 / 4 / 1.15 + 0.1,
        ),
        [0, 2, 4],
      );
    });

    test('каждое второе считается от верхнего: у четырёх делений подписаны верхнее и третье сверху', () {
      expect(axisLabelIndices(count: 4, plotHeight: 40, labelHeight: 30), [
        1,
        3,
      ]);
    });

    test('пустой список, одно деление', () {
      expect(
        axisLabelIndices(count: 0, plotHeight: 100, labelHeight: 10),
        isEmpty,
      );
      expect(axisLabelIndices(count: 1, plotHeight: 100, labelHeight: 10), [0]);
    });
  });

  group('nearestLineIndex: ближайшая точка по горизонтали', () {
    const plot = Rect.fromLTRB(
      10,
      0,
      110,
      100,
    ); // шесть точек через 20 pt: x = 10, 30, 50, 70, 90, 110
    int at(double x) => nearestLineIndex(x: x, plot: plot, count: 6);

    test('точно над точкой', () {
      for (var i = 0; i < 6; i++) {
        expect(at(10 + 20.0 * i), i);
      }
    });

    test('середина между точками уходит к следующей (округление половины вверх), чуть левее — к предыдущей', () {
      expect(at(19.999), 0);
      expect(at(20), 1);
      expect(at(39.999), 1);
      expect(at(40), 2);
    });

    test('за краями области — крайняя точка', () {
      expect(at(-50), 0);
      expect(at(0), 0);
      expect(at(500), 5);
    });

    test('одна точка и пустой ряд', () {
      expect(nearestLineIndex(x: 77, plot: plot, count: 1), 0);
      expect(nearestLineIndex(x: 77, plot: plot, count: 0), 0);
    });
  });

  group('barGroupIndexAt: зона группы — всё её место до границы соседней', () {
    const plot = Rect.fromLTRB(
      10,
      0,
      110,
      100,
    ); // пять групп по 20 pt: границы 10, 30, 50, 70, 90, 110
    int at(double x) => barGroupIndexAt(x: x, plot: plot, count: 5);

    test('граница между группами: левая точка границы уже в правой группе', () {
      expect(at(29.999), 0);
      expect(at(30), 1);
      expect(at(49.999), 1);
      expect(at(50), 2);
      expect(at(89.999), 3);
      expect(at(90), 4);
    });

    test('вся зона группы, а не только видимый столбец', () {
      for (final x in [30.5, 35.0, 40.0, 45.0, 49.5]) {
        expect(at(x), 1, reason: '$x');
      }
    });

    test('за краями области — крайняя группа; одна группа и пустой список', () {
      expect(at(-10), 0);
      expect(at(10), 0);
      expect(at(110), 4);
      expect(at(1000), 4);
      expect(barGroupIndexAt(x: 50, plot: plot, count: 1), 0);
      expect(barGroupIndexAt(x: 50, plot: plot, count: 0), 0);
    });
  });
}
