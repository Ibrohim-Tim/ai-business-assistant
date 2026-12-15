import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/ui/chart_motion.dart' show leftToRightReveal;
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

/// Линия ряда: точки соединены, пропуски рвут линию, последняя точка крупнее, у неполного месяца — пустой кружок. Слева подписи оси
/// Y (3–5 делений, шкала `axisScaleFor`), нулевая линия видна, если ноль на оси. [selectedIndex] — выбранная точка (направляющая и
/// крупный значок).
class LineChartPainter extends CustomPainter {
  LineChartPainter({
    required this.values,
    required this.labels,
    required this.partialLast,
    required this.textScaler,
    required this.labelStyle,
    required this.palette,
    this.showEndValues = false,
    this.showAxis = true,
    this.zeroBased = false,
    this.selectedIndex,
    this.hideAmounts = false,
    this.progress = 1,
    Color? color,
  }) : color = color ?? palette.line;

  /// Ход появления от 0 до 1: линия, точки и подписи значений выводятся слева направо; оси и подписи месяцев стоят на месте.
  final double progress;

  /// «Скрывать суммы»: подписи денежных значений (деления оси, значения концов линии) не рисуются; подписи месяцев остаются.
  final bool hideAmounts;

  final List<int?> values;
  final List<String> labels;
  final bool partialLast;
  final TextScaler textScaler;
  final TextStyle labelStyle;

  /// Цвета сетки, осей и точек для текущей темы.
  final ChartPalette palette;

  /// Подписать значения первой и последней точки (прибыль).
  final bool showEndValues;

  /// Подписи оси Y слева (единицу оси подписывает сама карточка).
  final bool showAxis;

  /// Ось всегда содержит ноль (прибыль).
  final bool zeroBased;

  /// Выбранная точка (номер в ряду) или `null`.
  final int? selectedIndex;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = textScaler.scale(1);
    final axisStyle = labelStyle.copyWith(color: palette.axisText);
    final layout = lineChartLayout(
      size: size,
      values: values,
      textScaler: textScaler,
      labelStyle: axisStyle,
      showAxis: showAxis,
      zeroBased: zeroBased,
    );
    final geometry = layout.geometry;
    final plot = geometry.plot;
    final ticks = geometry.ticks;
    final lo = ticks.isEmpty ? 0 : ticks.first;
    final hi = ticks.isEmpty ? 0 : ticks.last;
    double yOfTick(int tick) => hi == lo
        ? plot.center.dy
        : plot.bottom - plot.height * (tick - lo) / (hi - lo);

    final grid = Paint()
      ..color = palette.grid
      ..strokeWidth = 1;
    for (final tick in ticks) {
      final y = yOfTick(tick);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
    }
    // нулевая линия: заметнее сетки, если ноль на оси (прибыль, любая ось через ноль)
    if (ticks.contains(0)) {
      canvas.drawLine(
        Offset(plot.left, yOfTick(0)),
        Offset(plot.right, yOfTick(0)),
        Paint()
          ..color = palette.outline
          ..strokeWidth = 1.5,
      );
    }
    final axis = layout.scale;
    if (axis != null && !hideAmounts) {
      // подпись стоит над своей линией сетки, справа в левом поле: с подписями месяцев внизу не пересекается
      for (final i in layout.labelTicks) {
        _paintLabel(
          canvas,
          axis.format(ticks[i]),
          axisStyle,
          textScaler,
          Offset(layout.leftBand, yOfTick(ticks[i]) - 2),
          width: size.width,
          align: Alignment.bottomRight,
        );
      }
    }

    final selected = selectedIndex;
    if (selected != null &&
        selected >= 0 &&
        selected < geometry.points.length) {
      final p = geometry.points[selected];
      final x = p?.dx ?? _xOf(plot, selected);
      canvas.drawLine(
        Offset(x, plot.top),
        Offset(x, plot.bottom),
        Paint()
          ..color = palette.outline
          ..strokeWidth = 1,
      );
    }

    canvas.save();
    canvas.clipRect(leftToRightReveal(plot, progress, size));
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = palette.lineWidth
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
        Paint()..color = hollow ? palette.marker : color,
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
    // выбранная точка: крупный значок с белой серединой поверх остальных
    if (selected != null &&
        selected >= 0 &&
        selected < geometry.points.length) {
      final p = geometry.points[selected];
      if (p != null) {
        canvas.drawCircle(p, 8, Paint()..color = color);
        canvas.drawCircle(p, 3.5, Paint()..color = palette.marker);
      }
    }

    if (showEndValues && !hideAmounts && firstIndex >= 0) {
      final endScale = axis ?? lineScaleOf(values, zeroBased: zeroBased);
      for (final i in {firstIndex, lastIndex}) {
        final p = geometry.points[i]!;
        _paintLabel(
          canvas,
          endScale.format(values[i]!),
          axisStyle,
          textScaler,
          Offset(p.dx, p.dy - 10),
          width: size.width,
          align: Alignment.bottomCenter,
        );
      }
    }

    canvas.restore();

    for (final i in visibleLabelIndices(
      count: labels.length,
      width: plot.width,
      textScale: scale,
    )) {
      final p = geometry.points[i];
      final x = p?.dx ?? _xOf(plot, i);
      _paintLabel(
        canvas,
        labels[i],
        axisStyle,
        textScaler,
        Offset(x, plot.bottom + 6),
        width: size.width,
      );
    }
  }

  double _xOf(Rect plot, int i) => values.length == 1
      ? plot.center.dx
      : plot.left + plot.width * i / (values.length - 1);

  @override
  bool shouldRepaint(LineChartPainter old) =>
      old.progress != progress ||
      old.hideAmounts != hideAmounts ||
      old.values != values ||
      old.labels != labels ||
      old.partialLast != partialLast ||
      old.textScaler != textScaler ||
      old.showEndValues != showEndValues ||
      old.showAxis != showAxis ||
      old.zeroBased != zeroBased ||
      old.selectedIndex != selectedIndex ||
      old.color != color ||
      old.palette != palette ||
      old.labelStyle != labelStyle;
}

/// Столбец на ходе появления [progress]: растёт от нулевой линии (у положительного значения это низ, у отрицательного верх).
Rect grownBar(Rect full, int value, double progress) {
  if (progress >= 1) return full;
  final p = progress.clamp(0.0, 1.0);
  return value >= 0
      ? Rect.fromLTRB(
          full.left,
          full.bottom - full.height * p,
          full.right,
          full.bottom,
        )
      : Rect.fromLTRB(
          full.left,
          full.top,
          full.right,
          full.top + full.height * p,
        );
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

/// Вертикальные столбцы: один ряд (платежи по неделям) или два (доходы и расходы). Слева подписи оси Y (3–5 делений), ноль на оси.
/// [selectedIndex] — выбранная группа: её место (до границы соседних) закрашено.
class BarChartPainter extends CustomPainter {
  BarChartPainter({
    required this.groups,
    required this.colors,
    required this.textScaler,
    required this.labelStyle,
    required this.palette,
    this.showValues = false,
    this.showAxis = true,
    this.selectedIndex,
    this.hideAmounts = false,
    this.progress = 1,
  });

  /// Ход появления от 0 до 1: столбцы растут от нулевой линии, значки «?» над группами появляются в конце.
  final double progress;

  /// «Скрывать суммы»: деления оси и значения над столбцами не рисуются.
  final bool hideAmounts;

  final List<BarGroup> groups;
  final List<Color> colors;
  final TextScaler textScaler;
  final TextStyle labelStyle;

  /// Цвета сетки, осей и столбцов для текущей темы.
  final ChartPalette palette;

  /// Подписать значение над каждым столбцом, если хватает места.
  final bool showValues;

  /// Подписи оси Y слева.
  final bool showAxis;

  /// Выбранная группа или `null`.
  final int? selectedIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = textScaler.scale(1);
    final style = labelStyle.copyWith(color: palette.axisText);
    final layout = barChartLayout(
      size: size,
      groups: [for (final g in groups) g.values],
      textScaler: textScaler,
      labelStyle: style,
      showAxis: showAxis,
    );
    final geometry = layout.geometry;
    final plot = geometry.plot;
    final lo = geometry.ticks.first;
    final hi = geometry.ticks.last;
    double yOfTick(int tick) => hi == lo
        ? plot.bottom
        : plot.bottom - plot.height * (tick - lo) / (hi - lo);

    final selected = selectedIndex;
    if (selected != null && selected >= 0 && selected < groups.length) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            plot.left + geometry.slot * selected,
            plot.top,
            plot.left + geometry.slot * (selected + 1),
            plot.bottom,
          ),
          const Radius.circular(4),
        ),
        Paint()..color = palette.selection,
      );
    }

    final grid = Paint()
      ..color = palette.grid
      ..strokeWidth = 1;
    for (final tick in geometry.ticks) {
      final y = yOfTick(tick);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
    }
    final axis = layout.scale;
    if (axis != null && !hideAmounts) {
      for (final i in layout.labelTicks) {
        _paintLabel(
          canvas,
          axis.format(geometry.ticks[i]),
          style,
          textScaler,
          Offset(layout.leftBand, yOfTick(geometry.ticks[i]) - 2),
          width: size.width,
          align: Alignment.bottomRight,
        );
      }
    }

    // подпись значения над столбцом: в той же шкале, что и ось, если помещается в место группы
    final valueScale = axis ?? barScaleOf([for (final g in groups) g.values]);
    final valueTexts = [
      for (final g in groups)
        for (final v in g.values)
          if (v != null) valueScale.format(v),
    ];
    final valueChars = valueTexts.fold<int>(
      3,
      (m, t) => t.length > m ? t.length : m,
    );
    final valueFits =
        showValues &&
        !hideAmounts &&
        geometry.slot >= estimatedLabelWidth(scale, chars: valueChars);
    for (var g = 0; g < groups.length; g++) {
      final group = groups[g];
      for (var s = 0; s < group.values.length; s++) {
        final full = geometry.bars[g][s];
        if (full == null) continue;
        final rect = grownBar(full, group.values[s]!, progress);
        final color = colors[s % colors.length];
        final rrect = RRect.fromRectAndCorners(
          rect,
          topLeft: const Radius.circular(3),
          topRight: const Radius.circular(3),
        );
        if (group.partial) {
          canvas.drawRRect(rrect, Paint()..color = palette.marker);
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
          final v = group.values[s]!;
          _paintLabel(
            canvas,
            valueScale.format(v),
            style,
            textScaler,
            Offset(rect.center.dx, rect.top - 3),
            width: size.width,
            align: Alignment.bottomCenter,
          );
        }
      }
      if (group.unknownAbove && progress >= 1) {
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
            ..color = palette.outline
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
        ..color = palette.outline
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
      old.progress != progress ||
      old.hideAmounts != hideAmounts ||
      old.groups != groups ||
      old.colors != colors ||
      old.textScaler != textScaler ||
      old.showValues != showValues ||
      old.showAxis != showAxis ||
      old.selectedIndex != selectedIndex ||
      old.palette != palette ||
      old.labelStyle != labelStyle;
}
