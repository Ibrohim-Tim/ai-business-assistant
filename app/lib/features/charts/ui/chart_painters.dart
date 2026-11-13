import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/format/compact_money.dart';
import 'chart_colors.dart';
import 'chart_layout.dart';

/// Знак внутри пунктирной рамки неизвестной суммы.
const String unknownAmountMark = '?';

/// Подписи осей и значений рисуются прямо на холсте: так прореживание и положение считает та же чистая функция раскладки,
/// что и тесты. Сам холст в дерево семантики не входит (его закрывает подпись карточки).

void _paintLabel(
  Canvas canvas,
  String text,
  TextStyle style,
  TextScaler scaler,
  Offset anchor, {
  required double width,
  Alignment align = Alignment.topCenter,
}) {
  final painter = measureLabel(text, style, scaler);
  final dx = anchor.dx - painter.width * (align.x + 1) / 2;
  final dy = anchor.dy - painter.height * (align.y + 1) / 2;
  painter.paint(
    canvas,
    Offset(dx.clamp(0, math.max(0, width - painter.width)), dy),
  );
}

void _dashedRect(Canvas canvas, Rect rect, Paint paint) {
  final path = Path()
    ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(3)));
  for (final metric in path.computeMetrics()) {
    var d = 0.0;
    while (d < metric.length) {
      canvas.drawPath(
        metric.extractPath(d, math.min(d + 4, metric.length)),
        paint,
      );
      d += 7;
    }
  }
}

/// Линия ряда: точки соединены, пропуски рвут линию, последняя точка крупнее, у неполного месяца — пустой кружок.
class LineChartPainter extends CustomPainter {
  LineChartPainter({
    required this.values,
    required this.labels,
    required this.partialLast,
    required this.textScaler,
    required this.labelStyle,
    required this.unit,
    this.showEndValues = false,
    this.showAxis = true,
    this.zeroBased = false,
    this.color = ChartColors.line,
  });

  final List<int?> values;
  final List<String> labels;
  final bool partialLast;
  final TextScaler textScaler;
  final TextStyle labelStyle;
  final AxisUnit unit;

  /// Подписать значения первой и последней точки (прибыль).
  final bool showEndValues;

  /// Подписи оси Y: наименьшее и наибольшее деления слева (единица оси подписывается над графиком самой карточкой).
  final bool showAxis;

  /// Ось всегда содержит ноль (прибыль).
  final bool zeroBased;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = textScaler.scale(1);
    final band = labelBandHeight(scale);
    final axisStyle = labelStyle.copyWith(color: ChartColors.axisText);
    // крайние деления оси считает та же функция, что и раскладку линии; ширина левого поля по самой длинной подписи
    final axisTicks = showAxis
        ? lineTicks(values, includeZero: zeroBased)
        : const <int>[];
    final axisTexts = [
      if (axisTicks.isNotEmpty) axisTickText(axisTicks.first, unit),
      if (axisTicks.length > 1) axisTickText(axisTicks.last, unit),
    ];
    final leftBand = axisTexts.isEmpty
        ? 0.0
        : axisTexts
                  .map((t) => measureLabel(t, axisStyle, textScaler).width)
                  .reduce(math.max) +
              4;
    final geometry = computeLinePlot(
      size: size,
      values: values,
      topPad: plotTopPadFor(scale),
      bottomBand: band,
      leftBand: leftBand,
      includeZero: zeroBased,
    );
    final plot = geometry.plot;

    final grid = Paint()
      ..color = ChartColors.grid
      ..strokeWidth = 1;
    for (final tick in geometry.ticks) {
      final lo = geometry.ticks.first;
      final hi = geometry.ticks.last;
      final y = hi == lo
          ? plot.center.dy
          : plot.bottom - plot.height * (tick - lo) / (hi - lo);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
    }

    if (axisTexts.isNotEmpty) {
      // подпись стоит над своей линией сетки, справа в левом поле: с подписями месяцев внизу не пересекается
      final lo = geometry.ticks.first;
      final hi = geometry.ticks.last;
      for (final (i, tick) in [lo, if (hi != lo) hi].indexed) {
        final y = hi == lo
            ? plot.center.dy
            : plot.bottom - plot.height * (tick - lo) / (hi - lo);
        _paintLabel(
          canvas,
          axisTexts[i],
          axisStyle,
          textScaler,
          Offset(leftBand, y - 2),
          width: size.width,
          align: Alignment.bottomRight,
        );
      }
    }

    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // Линия — отрезки между соседними точками со значениями; одиночная точка (соседи без значений) линии не даёт, только кружок.
    Path? run;
    var runPoints = 0;
    for (final p in geometry.points) {
      if (p == null) {
        if (run != null && runPoints > 1) canvas.drawPath(run, line);
        run = null;
        runPoints = 0;
        continue;
      }
      if (run == null) {
        run = Path()..moveTo(p.dx, p.dy);
      } else {
        run.lineTo(p.dx, p.dy);
      }
      runPoints++;
    }
    if (run != null && runPoints > 1) canvas.drawPath(run, line);

    final lastIndex = geometry.points.lastIndexWhere((p) => p != null);
    final firstIndex = geometry.points.indexWhere((p) => p != null);
    for (var i = 0; i < geometry.points.length; i++) {
      final p = geometry.points[i];
      if (p == null) continue;
      final isLast = i == lastIndex;
      final hollow = isLast && partialLast;
      canvas.drawCircle(
        p,
        isLast ? 5 : 3,
        Paint()..color = hollow ? Colors.white : color,
      );
      if (hollow) {
        canvas.drawCircle(
          p,
          5,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }
    }

    if (showEndValues && firstIndex >= 0) {
      for (final i in {firstIndex, lastIndex}) {
        final p = geometry.points[i]!;
        _paintLabel(
          canvas,
          formatAxisValue(values[i]!, unit),
          labelStyle.copyWith(color: ChartColors.axisText),
          textScaler,
          Offset(p.dx, p.dy - 10),
          width: size.width,
          align: Alignment.bottomCenter,
        );
      }
    }

    final style = labelStyle.copyWith(color: ChartColors.axisText);
    for (final i in visibleLabelIndices(
      count: labels.length,
      width: plot.width,
      textScale: scale,
    )) {
      final p = geometry.points[i];
      final x =
          p?.dx ??
          (values.length == 1
              ? plot.center.dx
              : plot.left + plot.width * i / (values.length - 1));
      _paintLabel(
        canvas,
        labels[i],
        style,
        textScaler,
        Offset(x, plot.bottom + 6),
        width: size.width,
      );
    }
  }

  @override
  bool shouldRepaint(LineChartPainter old) =>
      old.values != values ||
      old.labels != labels ||
      old.partialLast != partialLast ||
      old.textScaler != textScaler ||
      old.unit != unit ||
      old.showEndValues != showEndValues ||
      old.showAxis != showAxis ||
      old.zeroBased != zeroBased ||
      old.color != color ||
      old.labelStyle != labelStyle;
}

/// Группа столбцов: подпись, значения по рядам, признак неполного периода и неизвестной суммы.
class BarGroup {
  const BarGroup({
    required this.label,
    required this.values,
    this.partial = false,
    this.unknownAbove = false,
  });

  final String label;
  final List<int?> values;

  /// Неполный период: столбцы контуром без заливки.
  final bool partial;

  /// Над группой пунктирный знак «?»: срок есть, сумма пока неизвестна.
  final bool unknownAbove;
}

/// Вертикальные столбцы: один ряд (платежи по неделям) или два (доходы и расходы).
class BarChartPainter extends CustomPainter {
  BarChartPainter({
    required this.groups,
    required this.colors,
    required this.textScaler,
    required this.labelStyle,
    required this.unit,
    this.showValues = false,
  });

  final List<BarGroup> groups;
  final List<Color> colors;
  final TextScaler textScaler;
  final TextStyle labelStyle;
  final AxisUnit unit;

  /// Подписать значение над каждым столбцом, если хватает места.
  final bool showValues;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = textScaler.scale(1);
    final geometry = computeBarPlot(
      size: size,
      groups: [for (final g in groups) g.values],
      topPad: plotTopPadFor(scale),
      bottomBand: labelBandHeight(scale),
    );
    final plot = geometry.plot;

    final grid = Paint()
      ..color = ChartColors.grid
      ..strokeWidth = 1;
    final lo = geometry.ticks.first;
    final hi = geometry.ticks.last;
    for (final tick in geometry.ticks) {
      final y = hi == lo
          ? plot.bottom
          : plot.bottom - plot.height * (tick - lo) / (hi - lo);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
    }

    final style = labelStyle.copyWith(color: ChartColors.axisText);
    final valueFits =
        showValues && geometry.slot >= estimatedLabelWidth(scale, chars: 3);
    for (var g = 0; g < groups.length; g++) {
      final group = groups[g];
      for (var s = 0; s < group.values.length; s++) {
        final rect = geometry.bars[g][s];
        if (rect == null) continue;
        final color = colors[s % colors.length];
        final rrect = RRect.fromRectAndCorners(
          rect,
          topLeft: const Radius.circular(3),
          topRight: const Radius.circular(3),
        );
        if (group.partial) {
          canvas.drawRRect(rrect, Paint()..color = Colors.white);
          canvas.drawRRect(
            rrect.deflate(1),
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2,
          );
        } else {
          canvas.drawRRect(rrect, Paint()..color = color);
        }
        if (valueFits) {
          _paintLabel(
            canvas,
            formatAxisValue(group.values[s]!, unit),
            style,
            textScaler,
            Offset(rect.center.dx, rect.top - 3),
            width: size.width,
            align: Alignment.bottomCenter,
          );
        }
      }
      if (group.unknownAbove) {
        final top = geometry.bars[g]
            .whereType<Rect>()
            .map((r) => r.top)
            .fold<double>(plot.bottom, math.min);
        final box = unknownAmountBox(
          centerX: geometry.centers[g],
          slot: geometry.slot,
          barTop: top,
          valueLabel: valueFits,
        );
        _dashedRect(
          canvas,
          box,
          Paint()
            ..color = ChartColors.outline
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
        _paintLabel(
          canvas,
          unknownAmountMark,
          style.copyWith(fontWeight: FontWeight.w700),
          textScaler,
          box.center,
          width: size.width,
          align: Alignment.center,
        );
      }
    }

    canvas.drawLine(
      Offset(plot.left, plot.bottom),
      Offset(plot.right, plot.bottom),
      Paint()
        ..color = ChartColors.outline
        ..strokeWidth = 1,
    );

    for (final i in visibleLabelIndices(
      count: groups.length,
      width: plot.width,
      textScale: scale,
      labelChars: groups.map((g) => g.label.length).fold(1, math.max),
    )) {
      _paintLabel(
        canvas,
        groups[i].label,
        style,
        textScaler,
        Offset(geometry.centers[i], plot.bottom + 6),
        width: size.width,
      );
    }
  }

  @override
  bool shouldRepaint(BarChartPainter old) =>
      old.groups != groups ||
      old.colors != colors ||
      old.textScaler != textScaler ||
      old.unit != unit ||
      old.showValues != showValues ||
      old.labelStyle != labelStyle;
}
