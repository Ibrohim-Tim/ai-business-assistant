import 'dart:math' as math;

import 'package:flutter/painting.dart';

import '../../../core/format/compact_money.dart';

// Чистые функции раскладки графиков: график или список значений, какие подписи осей показать, высоты, координаты точек и
// столбцов. Без виджетов и без обращения к платформе, поэтому проверяются обычными тестами на фиксированных рядах.

/// Размер подписей осей (до масштаба шрифта).
const double chartLabelFontSize = 12;

/// Выше этого масштаба шрифта график заменяется списком значений: подписи занимают больше места, чем сам график.
const double valueListTextScale = 2.5;

/// Меньше этого расстояния между соседними точками (pt) точки слипаются: график заменяется списком.
const double minPointSpacing = 6;

/// Что показать вместо ряда.
enum ChartPresentation { chart, valueList }

/// Ширина подписи оси по числу знаков и масштабу шрифта (оценка: средний знак 0,62 em и запас на промежуток).
double estimatedLabelWidth(double textScale, {int chars = 4}) =>
    chars * 0.62 * chartLabelFontSize * textScale + 6;

/// Какие подписи оси показать: каждая [step]-я с конца (последняя показывается всегда), чтобы подписи не слипались.
/// Пустой список при пустом ряде.
List<int> visibleLabelIndices({
  required int count,
  required double width,
  required double textScale,
  int labelChars = 4,
}) {
  if (count <= 0 || width <= 0) return const [];
  final slot = width / count;
  final step = math.max(
    1,
    (estimatedLabelWidth(textScale, chars: labelChars) / slot).ceil(),
  );
  return [
    for (var i = 0; i < count; i++)
      if ((count - 1 - i) % step == 0) i,
  ];
}

/// График или список значений. Список: меньше двух точек (линии нет), шрифт крупнее [valueListTextScale], точки ближе
/// [minPointSpacing] или после прореживания остаётся меньше двух подписей оси.
ChartPresentation choosePresentation({
  required double width,
  required double textScale,
  required int points,
  int labelChars = 4,
}) {
  if (points < 2) return ChartPresentation.valueList;
  if (textScale > valueListTextScale) return ChartPresentation.valueList;
  if (width / points < minPointSpacing) return ChartPresentation.valueList;
  final labels = visibleLabelIndices(
    count: points,
    width: width,
    textScale: textScale,
    labelChars: labelChars,
  );
  if (labels.length < 2) return ChartPresentation.valueList;
  return ChartPresentation.chart;
}

/// Высота области рисования: растёт с масштабом шрифта до предела (при 2,0 и выше +30).
double plotHeight(double textScale) =>
    140 + 30 * (math.min(math.max(textScale, 1.0), 2.0) - 1.0);

/// Высота полосы подписей под графиком.
double labelBandHeight(double textScale) =>
    chartLabelFontSize * textScale * 1.25 + 8;

/// Поле над областью рисования под подписи значений и пунктирный знак вопроса: растёт с масштабом шрифта (подпись значения
/// крупнее и без поля налезла бы на подпись над графиком).
double plotTopPadFor(double textScale) =>
    8 + chartLabelFontSize * textScale * 1.25;

/// Полная высота графика: поле сверху, область рисования, полоса подписей.
double chartHeight(double textScale) =>
    plotTopPadFor(textScale) +
    plotHeight(textScale) +
    labelBandHeight(textScale);

/// Область рисования, деления оси и положение точек линии.
class LinePlot {
  const LinePlot({
    required this.plot,
    required this.ticks,
    required this.points,
  });

  final Rect plot;

  /// Деления оси в копейках по возрастанию.
  final List<int> ticks;

  /// Положение точек ряда; `null` — значения нет (в этой точке линия рвётся).
  final List<Offset?> points;
}

/// Деления оси линии (3–5, `axisTicks`) по значениям ряда (пропуски не считаются); [includeZero] — ось всегда содержит ноль (прибыль). Пусто, если
/// значений нет. Одна функция и для раскладки, и для подписей оси, и для решения «ось усечена?» (`axisIsTruncated`).
List<int> lineTicks(List<int?> values, {bool includeZero = false}) {
  final present = [for (final v in values) ?v];
  if (present.isEmpty) return const [];
  return axisTicks(
    minKopecks: present.reduce(math.min),
    maxKopecks: present.reduce(math.max),
    includeZero: includeZero,
  );
}

/// Шкала подписей оси линии по её делениям (единица и знаки); без значений рубли.
AxisScale lineScaleOf(List<int?> values, {bool zeroBased = false}) =>
    axisScaleFor(lineTicks(values, includeZero: zeroBased));

/// То же для столбцов.
AxisScale barScaleOf(List<List<int?>> groups) => axisScaleFor(barTicks(groups));

/// Раскладка линии: точки по горизонтали поровну (одна точка — по центру), по вертикали по круглым делениям оси.
LinePlot computeLinePlot({
  required Size size,
  required List<int?> values,
  required double topPad,
  required double bottomBand,
  double leftBand = 0,
  double sidePad = 6,
  bool includeZero = false,
}) {
  final plot = Rect.fromLTRB(
    leftBand + sidePad,
    topPad,
    math.max(leftBand + sidePad, size.width - sidePad),
    math.max(topPad, size.height - bottomBand),
  );
  final present = [for (final v in values) ?v];
  if (present.isEmpty) {
    return LinePlot(
      plot: plot,
      ticks: const [],
      points: [for (final _ in values) null],
    );
  }
  final ticks = lineTicks(values, includeZero: includeZero);
  final lo = ticks.first;
  final hi = ticks.last;
  final points = <Offset?>[];
  for (var i = 0; i < values.length; i++) {
    final v = values[i];
    if (v == null) {
      points.add(null);
      continue;
    }
    final x = values.length == 1
        ? plot.center.dx
        : plot.left + plot.width * i / (values.length - 1);
    final y = hi == lo
        ? plot.center.dy
        : plot.bottom - plot.height * (v - lo) / (hi - lo);
    points.add(Offset(x, y));
  }
  return LinePlot(plot: plot, ticks: ticks, points: points);
}

/// Деления оси столбцов (3–5): ноль всегда на оси; без значений одно деление 0.
List<int> barTicks(List<List<int?>> groups) {
  final present = [
    for (final g in groups)
      for (final v in g) ?v,
  ];
  if (present.isEmpty) return const [0];
  return axisTicks(
    minKopecks: present.reduce(math.min),
    maxKopecks: present.reduce(math.max),
    includeZero: true,
  );
}

/// Область рисования, деления оси и прямоугольники столбцов.
class BarPlot {
  const BarPlot({
    required this.plot,
    required this.ticks,
    required this.bars,
    required this.slot,
    required this.centers,
  });

  final Rect plot;
  final List<int> ticks;

  /// Столбцы: по группам и рядам; `null` — значения нет.
  final List<List<Rect?>> bars;

  /// Ширина места одной группы.
  final double slot;

  /// Горизонтальные центры групп (для подписей).
  final List<double> centers;
}

/// Раскладка столбцов: группа за группой поровну; в группе [seriesCount] столбцов рядом, ширина столбца от 6 до 28 pt;
/// нулевая линия всегда внутри оси.
BarPlot computeBarPlot({
  required Size size,
  required List<List<int?>> groups,
  required double topPad,
  required double bottomBand,
  double leftBand = 0,
  double sidePad = 6,
}) {
  final plot = Rect.fromLTRB(
    leftBand + sidePad,
    topPad,
    math.max(leftBand + sidePad, size.width - sidePad),
    math.max(topPad, size.height - bottomBand),
  );
  final ticks = barTicks(groups);
  final lo = ticks.first;
  final hi = ticks.last;
  final slot = groups.isEmpty ? plot.width : plot.width / groups.length;
  final series = groups.isEmpty
      ? 1
      : groups.map((g) => g.length).reduce(math.max);
  const gap = 2.0;
  final barWidth = math.max(
    6.0,
    math.min(28.0, (slot * 0.72 - gap * (series - 1)) / series),
  );
  double yOf(int v) =>
      hi == lo ? plot.bottom : plot.bottom - plot.height * (v - lo) / (hi - lo);
  final zeroY = yOf(0);
  final bars = <List<Rect?>>[];
  final centers = <double>[];
  for (var g = 0; g < groups.length; g++) {
    final center = plot.left + slot * (g + 0.5);
    centers.add(center);
    final groupWidth = barWidth * series + gap * (series - 1);
    final row = <Rect?>[];
    for (var s = 0; s < groups[g].length; s++) {
      final v = groups[g][s];
      if (v == null) {
        row.add(null);
        continue;
      }
      final left = center - groupWidth / 2 + s * (barWidth + gap);
      final y = yOf(v);
      row.add(
        Rect.fromLTRB(
          left,
          math.min(y, zeroY),
          left + barWidth,
          math.max(y, zeroY),
        ),
      );
    }
    bars.add(row);
  }
  return BarPlot(
    plot: plot,
    ticks: ticks,
    bars: bars,
    slot: slot,
    centers: centers,
  );
}

/// Размер текста подписи с учётом масштаба; нужен painter-у для измерения.
TextPainter measureLabel(String text, TextStyle style, TextScaler scaler) =>
    TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();

/// Пунктирная рамка «?» над группой столбцов (срок есть, сумма пока неизвестна): по центру группы, шириной 80% места группы,
/// но не больше 30 pt, высотой 22; над самым высоким столбцом группы ([barTop]), а если над столбцом подписано значение
/// ([valueLabel]), то выше этой подписи; не выше верхнего края холста.
Rect unknownAmountBox({
  required double centerX,
  required double slot,
  required double barTop,
  required bool valueLabel,
}) => Rect.fromCenter(
  center: Offset(centerX, math.max(11, barTop - (valueLabel ? 34 : 18))),
  width: math.min(slot * 0.8, 30),
  height: 22,
);

// ---- шкала оси Y и выбор точки: раскладка, общая для рисования и для нажатий

/// Какие деления оси подписывать: все, если подписи не налезают друг на друга (расстояние между соседними делениями не меньше
/// 1,15 высоты подписи), иначе каждое второе, считая от верхнего (верхнее подписано всегда).
List<int> axisLabelIndices({
  required int count,
  required double plotHeight,
  required double labelHeight,
}) {
  if (count <= 0) return const [];
  if (count == 1) return const [0];
  final spacing = plotHeight / (count - 1);
  final stride = spacing >= labelHeight * 1.15 ? 1 : 2;
  return [
    for (var i = 0; i < count; i++)
      if ((count - 1 - i) % stride == 0) i,
  ];
}

/// Раскладка линейного графика целиком: область рисования с левым полем под подписи оси, шкала, подписываемые деления.
class LineChartLayout {
  const LineChartLayout({
    required this.geometry,
    required this.scale,
    required this.leftBand,
    required this.labelTicks,
  });

  final LinePlot geometry;

  /// Шкала подписей; `null`, если оси нет (нет значений или подписи выключены).
  final AxisScale? scale;
  final double leftBand;

  /// Номера делений (в `geometry.ticks`), у которых стоит подпись.
  final List<int> labelTicks;
}

LineChartLayout lineChartLayout({
  required Size size,
  required List<int?> values,
  required TextScaler textScaler,
  required TextStyle labelStyle,
  bool showAxis = true,
  bool zeroBased = false,
}) {
  final scale = textScaler.scale(1);
  final ticks = showAxis
      ? lineTicks(values, includeZero: zeroBased)
      : const <int>[];
  final axisScale = ticks.isEmpty ? null : axisScaleFor(ticks);
  final measured = axisScale == null
      ? const <TextPainter>[]
      : [
          for (final t in ticks)
            measureLabel(axisScale.format(t), labelStyle, textScaler),
        ];
  final leftBand = measured.isEmpty
      ? 0.0
      : measured.map((p) => p.width).reduce(math.max) + 4;
  final geometry = computeLinePlot(
    size: size,
    values: values,
    topPad: plotTopPadFor(scale),
    bottomBand: labelBandHeight(scale),
    leftBand: leftBand,
    includeZero: zeroBased,
  );
  final labelHeight = measured.isEmpty ? 0.0 : measured.first.height;
  return LineChartLayout(
    geometry: geometry,
    scale: axisScale,
    leftBand: leftBand,
    labelTicks: axisLabelIndices(
      count: geometry.ticks.length,
      plotHeight: geometry.plot.height,
      labelHeight: labelHeight,
    ),
  );
}

/// Раскладка столбцов целиком (то же для столбцов): шкала и левое поле под подписи.
class BarChartLayout {
  const BarChartLayout({
    required this.geometry,
    required this.scale,
    required this.leftBand,
    required this.labelTicks,
  });

  final BarPlot geometry;
  final AxisScale? scale;
  final double leftBand;
  final List<int> labelTicks;
}

BarChartLayout barChartLayout({
  required Size size,
  required List<List<int?>> groups,
  required TextScaler textScaler,
  required TextStyle labelStyle,
  bool showAxis = true,
}) {
  final scale = textScaler.scale(1);
  final ticks = showAxis ? barTicks(groups) : const <int>[];
  final hasValues = groups.any((g) => g.any((v) => v != null));
  final axisScale = ticks.isEmpty || !hasValues ? null : axisScaleFor(ticks);
  final measured = axisScale == null
      ? const <TextPainter>[]
      : [
          for (final t in ticks)
            measureLabel(axisScale.format(t), labelStyle, textScaler),
        ];
  final leftBand = measured.isEmpty
      ? 0.0
      : measured.map((p) => p.width).reduce(math.max) + 4;
  final geometry = computeBarPlot(
    size: size,
    groups: groups,
    topPad: plotTopPadFor(scale),
    bottomBand: labelBandHeight(scale),
    leftBand: leftBand,
  );
  return BarChartLayout(
    geometry: geometry,
    scale: axisScale,
    leftBand: leftBand,
    labelTicks: axisLabelIndices(
      count: geometry.ticks.length,
      plotHeight: geometry.plot.height,
      labelHeight: measured.isEmpty ? 0 : measured.first.height,
    ),
  );
}

/// Ближайшая к горизонтальной координате [x] точка линии: точки стоят поровну от левого до правого края области [plot]
/// (одна точка — по центру). За краями области берётся крайняя точка.
int nearestLineIndex({
  required double x,
  required Rect plot,
  required int count,
}) {
  if (count <= 1) return 0;
  final position = (x - plot.left) / plot.width * (count - 1);
  return position.round().clamp(0, count - 1);
}

/// Группа столбцов под координатой [x]: зона группы — всё её место (`plot.width / count`) от границы соседней группы до границы
/// другой, шире видимого столбца. За краями области берётся крайняя группа.
int barGroupIndexAt({
  required double x,
  required Rect plot,
  required int count,
}) {
  if (count <= 1) return 0;
  final slot = plot.width / count;
  return ((x - plot.left) / slot).floor().clamp(0, count - 1);
}
