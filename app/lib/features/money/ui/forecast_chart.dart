import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../../../app/masked_text.dart';
import '../../../app/theme.dart';
import '../../../app/ui/chart_motion.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/compact_money.dart';
import '../../charts/ui/chart_colors.dart';
import '../../charts/ui/chart_widgets.dart' show ChartSemantics, chartAxisStyle;
import '../data/money_models.dart';
import '../domain/money_view.dart';

/// Подписи на самом графике (шкала, даты, события) показываются до этого масштаба шрифта; крупнее остаётся линия и строка со
/// значением выбранного дня под графиком.
const double forecastChartTextScaleMax = 2.0;

const String forecastChartHint =
    'Нажмите на график, чтобы увидеть остаток на любой день.';

/// Минимальное расстояние по вертикали между подписями концов линий.
const double forecastEndLabelGap = 14;

const String _nbsp = '\u{A0}';
const String _minus = '\u{2212}';

/// Роль цвета подписи: сам цвет берёт рисование из палитры темы.
enum LabelRole { axis, strong, muted, high, mid, low, danger }

/// Вид подписи на графике.
enum LabelKind { tick, date, today, end, eventTitle, eventWho, minimum }

/// Подпись на графике: текст, прямоугольник и роль цвета. Тесты проверяют, что прямоугольники не пересекаются.
class PlacedLabel {
  const PlacedLabel(this.kind, this.text, this.rect, this.role);

  final LabelKind kind;
  final String text;
  final Rect rect;
  final LabelRole role;
}

/// Данные графика: ряды в днях от даты данных (отрицательные — история), деления шкалы, единица, общий участок сценариев.
class ForecastChartModel {
  ForecastChartModel(MoneyForecast r) {
    asOf = r.asOf!;
    horizon = r.horizon;
    historyDays = historyDaysFor(r.horizon);
    for (final p in r.history) {
      final d = daysBetween(asOf, p.date);
      if (d < 0 && d >= -historyDays) historyPoints.add((d, p.balance));
    }
    historyPoints.sort((a, b) => a.$1.compareTo(b.$1));
    first = historyPoints.isEmpty ? 0 : historyPoints.first.$1;
    low = r.scenarios[0].series.map((p) => p.balance).toList();
    mid = r.scenarios[1].series.map((p) => p.balance).toList();
    high = r.scenarios[2].series.map((p) => p.balance).toList();
    var s = 0;
    while (s + 1 < mid.length &&
        low[s + 1] == mid[s + 1] &&
        mid[s + 1] == high[s + 1]) {
      s++;
    }
    split = s;
    final values = [...historyPoints.map((p) => p.$2), ...low, ...mid, ...high];
    final lo = values.reduce(math.min);
    final hi = values.reduce(math.max);
    ticks = axisTicks(minKopecks: lo, maxKopecks: hi);
    final maxAbs = values.map((v) => v.abs()).reduce(math.max);
    unit = maxAbs >= 100000000 ? AxisUnit.millions : AxisUnit.thousands;
    axisDecimals = _axisDecimals(ticks, unit);
    marks = [
      for (final e in largestEvents(r.events, 2))
        if (daysBetween(asOf, e.date) >= 0 &&
            daysBetween(asOf, e.date) <= horizon)
          e,
    ];
    if (r.scenarios[0].minBalance < 0) {
      minDay = daysBetween(asOf, r.scenarios[0].minDate);
      minValue = r.scenarios[0].minBalance;
    }
    startDate = historyPoints.isEmpty ? null : addDays(asOf, first);
  }

  late final CalendarDate asOf;
  late final int horizon, historyDays, first, split;
  final List<(int, int)> historyPoints = [];
  late final List<int> low, mid, high, ticks;
  late final AxisUnit unit;
  late final int axisDecimals;
  late final List<ForecastEvent> marks;
  int? minDay;
  int? minValue;
  late final CalendarDate? startDate;

  int get last => horizon;
  int get yMin => ticks.first;
  int get yMax => ticks.last;
  bool get zeroVisible => yMin <= 0 && yMax >= 0;
  bool get inMillions => unit == AxisUnit.millions;

  static int _axisDecimals(List<int> ticks, AxisUnit unit) {
    for (var d = 0; d <= 2; d++) {
      var part = unit.kopecks;
      for (var i = 0; i < d; i++) {
        part ~/= 10;
      }
      if (part > 0 && ticks.every((t) => t % part == 0)) return d;
    }
    return 2;
  }

  /// Подпись деления оси: «−6», «0», «2».
  String axisLabel(int kopecks) =>
      formatAxisValue(kopecks, unit, decimals: axisDecimals);

  /// Значение на конце линии и в строке дня: с одним знаком в миллионах («−4,8») и целое в тысячах.
  String shortValue(int kopecks) =>
      formatAxisValue(kopecks, unit, decimals: inMillions ? 1 : 0);

  /// Сумма с единицей: «−4,8 млн ₽», «232 тыс. ₽».
  String withUnit(int kopecks) => '${shortValue(kopecks)}$_nbsp${unit.label}';
}

/// Подписи шкалы по делениям; при «Скрывать суммы» шкалы нет вовсе.
List<String> tickLabels(ForecastChartModel model, {required bool hide}) =>
    hide ? const [] : [for (final t in model.ticks) model.axisLabel(t)];

/// Подпись события над графиком: дата и сумма со знаком «минус» («15 дек: −3,3 млн ₽»); при «Скрывать суммы» подписей нет.
String eventTitle(ForecastChartModel m, ForecastEvent e) =>
    '${formatShortDate(e.date)}: $_minus${m.withUnit(e.amount)}';

/// Геометрия и подписи графика. Одна и та же раскладка нужна рисованию и нажатию, поэтому точка под пальцем совпадает с нарисованной.
class ForecastChartPlan {
  ForecastChartPlan._(
    this.model,
    this.size,
    this.left,
    this.right,
    this.top,
    this.bottom,
  );

  final ForecastChartModel model;
  final Size size;
  final double left, right, top, bottom;
  final List<PlacedLabel> labels = [];
  final List<List<Offset>> strokes = [];
  Offset? minDot;

  /// Линия от подписи «Минимум» к красной точке, когда подпись пришлось поставить не вплотную.
  (Offset, Offset)? minLeader;

  double get plotW => size.width - left - right;
  double get plotH => size.height - top - bottom;
  Rect get plot => Rect.fromLTWH(left, top, plotW, plotH);

  double x(num day) =>
      left + (day - model.first) / (model.last - model.first) * plotW;
  double y(int value) =>
      top + (model.yMax - value) / (model.yMax - model.yMin) * plotH;

  /// Ближайший день прогноза (0…горизонт) под горизонтальной координатой.
  int dayAt(double dx) {
    final day = model.first + (dx - left) / plotW * (model.last - model.first);
    return day.round().clamp(0, model.last);
  }

  List<Offset> line(List<int> values, int from, int to) => [
    for (var d = from; d <= to; d++) Offset(x(d), y(values[d])),
  ];
}

Size _measure(String text, TextStyle style, TextScaler scaler) {
  final p = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
  )..layout();
  final s = p.size;
  p.dispose();
  return s;
}

bool _segmentHitsRect(Offset a, Offset b, Rect r) {
  // Liang–Barsky: отрезок пересекает прямоугольник, если его кусок внутри не пуст.
  var t0 = 0.0, t1 = 1.0;
  final dx = b.dx - a.dx, dy = b.dy - a.dy;
  bool clip(double p, double q) {
    if (p == 0) return q >= 0;
    final t = q / p;
    if (p < 0) {
      if (t > t1) return false;
      if (t > t0) t0 = t;
    } else {
      if (t < t0) return false;
      if (t < t1) t1 = t;
    }
    return true;
  }

  return clip(-dx, a.dx - r.left) &&
      clip(dx, r.right - a.dx) &&
      clip(-dy, a.dy - r.top) &&
      clip(dy, r.bottom - a.dy);
}

bool _rectHitsStrokes(Rect r, List<List<Offset>> strokes, double pad) {
  final box = r.inflate(pad);
  for (final s in strokes) {
    for (var i = 0; i + 1 < s.length; i++) {
      if (_segmentHitsRect(s[i], s[i + 1], box)) return true;
    }
  }
  return false;
}

/// Раскладывает подписи графика: шкала слева, даты снизу, «сегодня» сверху, значения на концах линий (раздвинуты не ближе
/// [forecastEndLabelGap]), две самые крупные оплаты рядом с падением остатка и «Минимум» у красной точки. Подпись, которой нет места
/// без наложения на линию или другую подпись, не рисуется (событие остаётся в списке на экране «Расчёт прогноза»).
ForecastChartPlan planForecastChart({
  required ForecastChartModel model,
  required Size size,
  required TextStyle style,
  required TextScaler scaler,
  required bool hide,
  bool showText = true,
}) {
  final tickTexts = showText ? tickLabels(model, hide: hide) : const <String>[];
  var tickW = 0.0;
  for (final t in tickTexts) {
    tickW = math.max(tickW, _measure(t, style, scaler).width);
  }
  final bold = style.copyWith(fontWeight: FontWeight.w600);
  final lineH = _measure('0', style, scaler).height;
  final endValues = [model.high.last, model.mid.last, model.low.last];
  var endW = 0.0;
  if (showText && !hide) {
    for (final v in endValues) {
      endW = math.max(endW, _measure(model.shortValue(v), bold, scaler).width);
    }
  }
  final plan = ForecastChartPlan._(
    model,
    size,
    tickW == 0 ? 6 : tickW + 10,
    endW == 0 ? 10 : endW + 12,
    showText ? lineH + 10 : 6,
    showText ? lineH * 1.5 + 8 : 6,
  );
  if (!showText) {
    _addStrokes(plan);
    return plan;
  }
  final plot = plan.plot;
  void add(PlacedLabel l) => plan.labels.add(l);

  // шкала слева
  for (var i = 0; i < model.ticks.length && i < tickTexts.length; i++) {
    final s = _measure(tickTexts[i], style, scaler);
    final cy = plan.y(model.ticks[i]);
    add(
      PlacedLabel(
        LabelKind.tick,
        tickTexts[i],
        Rect.fromLTWH(
          plan.left - 6 - s.width,
          cy - s.height / 2,
          s.width,
          s.height,
        ),
        LabelRole.axis,
      ),
    );
  }
  // даты по оси: начало истории, сегодня, середина и конец прогноза
  final days = <int>{model.first, 0, model.last ~/ 2, model.last}.toList()
    ..sort();
  var prevEnd = -100.0;
  for (final d in days) {
    final text = formatShortDate(addDays(model.asOf, d));
    final s = _measure(text, style, scaler);
    final dx = (plan.x(d) - s.width / 2).clamp(0.0, size.width - s.width);
    if (dx < prevEnd + 6) continue;
    add(
      PlacedLabel(
        LabelKind.date,
        text,
        Rect.fromLTWH(dx, plot.bottom + lineH / 2 + 3, s.width, s.height),
        LabelRole.axis,
      ),
    );
    prevEnd = dx + s.width;
  }
  // «сегодня»
  {
    final s = _measure('сегодня', style, scaler);
    final dx = (plan.x(0) - s.width / 2).clamp(0.0, size.width - s.width);
    add(
      PlacedLabel(
        LabelKind.today,
        'сегодня',
        Rect.fromLTWH(dx, 0, s.width, s.height),
        LabelRole.strong,
      ),
    );
  }
  _addStrokes(plan);
  final solid = <Rect>[for (final l in plan.labels) l.rect];

  // значения на концах линий: порядок сверху вниз по значениям, расстояние не меньше зазора
  if (!hide) {
    final roles = [LabelRole.high, LabelRole.mid, LabelRole.low];
    final order = [0, 1, 2]
      ..sort((a, b) => endValues[b].compareTo(endValues[a]));
    final gap = math.max(forecastEndLabelGap, lineH + 1);
    final ys = [for (final i in order) plan.y(endValues[i])];
    final lo = plot.top + lineH / 2, hi = plot.bottom - lineH / 2;
    for (var k = 0; k < ys.length; k++) {
      ys[k] = ys[k].clamp(lo, hi);
      if (k > 0) ys[k] = math.max(ys[k], ys[k - 1] + gap);
    }
    for (var k = ys.length - 1; k >= 0; k--) {
      if (ys[k] > hi) ys[k] = hi;
      if (k + 1 < ys.length) ys[k] = math.min(ys[k], ys[k + 1] - gap);
    }
    for (var k = 0; k < order.length; k++) {
      final text = model.shortValue(endValues[order[k]]);
      final s = _measure(text, bold, scaler);
      final r = Rect.fromLTWH(
        plot.right + 6,
        ys[k] - s.height / 2,
        s.width,
        s.height,
      );
      add(PlacedLabel(LabelKind.end, text, r, roles[order[k]]));
      solid.add(r);
    }
  }

  // «Минимум» у красной точки: ближайшее к точке свободное место, а если оно далеко, тонкая линия от подписи к точке
  final md = model.minDay, mv = model.minValue;
  if (md != null && mv != null) {
    final dot = Offset(plan.x(md), plan.y(mv));
    plan.minDot = dot;
    if (!hide) {
      final text = 'Минимум ${formatCompactRubles(mv)}';
      final s = _measure(text, bold, scaler);
      final dotRect = Rect.fromCircle(center: dot, radius: 6);
      Rect? best;
      var bestScore = double.infinity;
      for (var x0 = plot.left + 2; x0 + s.width <= plot.right - 2; x0 += 4) {
        for (var y0 = plot.top + 1; y0 + s.height <= plot.bottom - 1; y0 += 3) {
          final r = Rect.fromLTWH(x0, y0, s.width, s.height);
          final score = (r.center - dot).distance;
          if (score >= bestScore) continue;
          if (solid.any((o) => o.inflate(3).overlaps(r)) ||
              dotRect.overlaps(r) ||
              _rectHitsStrokes(r, plan.strokes, 2.5)) {
            continue;
          }
          best = r;
          bestScore = score;
        }
      }
      if (best != null) {
        add(PlacedLabel(LabelKind.minimum, text, best, LabelRole.danger));
        solid.add(best);
        if (!best.inflate(14).contains(dot)) {
          // линия от ближайшего к точке края подписи
          plan.minLeader = (
            Offset(
              dot.dx.clamp(best.left, best.right),
              dot.dy.clamp(best.top, best.bottom),
            ),
            dot,
          );
          // линия-выноска тоже занимает место: подписи платежей её не пересекают
          solid.add(Rect.fromPoints(plan.minLeader!.$1, dot).inflate(1));
        }
      }
    }
  }
  // две самые крупные оплаты горизонта
  if (!hide) {
    final todayX = plan.x(0);
    final vlines = [
      Rect.fromLTRB(todayX - 2, plot.top, todayX + 2, plot.bottom),
    ];
    for (final e in model.marks) {
      final d = daysBetween(model.asOf, e.date);
      final px = plan.x(d);
      final yBefore = plan.y(model.mid[math.max(0, d - 1)]);
      final yAfter = plan.y(model.mid[d]);
      final midY = (yBefore + yAfter) / 2;
      final title = eventTitle(model, e);
      final amountOnly = '$_minus${model.withUnit(e.amount)}';
      final variants = <List<(String, LabelKind, LabelRole)>>[
        [
          (title, LabelKind.eventTitle, LabelRole.strong),
          (e.label, LabelKind.eventWho, LabelRole.muted),
        ],
        [(amountOnly, LabelKind.eventTitle, LabelRole.strong)],
      ];
      var placed = false;
      for (final lines in variants) {
        final sizes = [
          for (final l in lines)
            _measure(l.$1, l.$2 == LabelKind.eventTitle ? bold : style, scaler),
        ];
        final w = sizes.map((s) => s.width).reduce(math.max);
        final h = sizes.fold<double>(0, (a, s) => a + s.height);
        for (final side in [1, -1]) {
          final x0 = side == 1 ? px + 6 : px - 6 - w;
          for (var step = 0; step < 60 && !placed; step++) {
            final off = (step.isEven ? 1 : -1) * (step ~/ 2) * 5.0;
            final y0 = midY - h / 2 + off;
            final r = Rect.fromLTWH(x0, y0, w, h);
            if (r.left < plot.left + 1 ||
                r.right > plot.right - 1 ||
                r.top < plot.top + 1 ||
                r.bottom > plot.bottom - 1) {
              continue;
            }
            if (solid.any((o) => o.inflate(3).overlaps(r)) ||
                vlines.any((o) => o.overlaps(r)) ||
                _rectHitsStrokes(r, plan.strokes, 2.5)) {
              continue;
            }
            var dy = y0;
            for (var i = 0; i < lines.length; i++) {
              add(
                PlacedLabel(
                  lines[i].$2,
                  lines[i].$1,
                  Rect.fromLTWH(x0, dy, sizes[i].width, sizes[i].height),
                  lines[i].$3,
                ),
              );
              dy += sizes[i].height;
            }
            solid.add(r);
            placed = true;
          }
          if (placed) break;
        }
        if (placed) break;
      }
    }
  }

  return plan;
}

void _addStrokes(ForecastChartPlan plan) {
  final m = plan.model;
  if (m.historyPoints.isNotEmpty) {
    plan.strokes.add([
      for (final p in m.historyPoints) Offset(plan.x(p.$1), plan.y(p.$2)),
      Offset(plan.x(0), plan.y(m.mid.first)),
    ]);
  }
  plan.strokes.add(plan.line(m.mid, 0, m.split));
  // вертикаль «сегодня» и нулевая пунктирная линия тоже препятствия для подписей
  plan.strokes.add([
    Offset(plan.x(0), plan.top),
    Offset(plan.x(0), plan.size.height - plan.bottom),
  ]);
  if (m.zeroVisible) {
    final zy = plan.y(0);
    plan.strokes.add([
      Offset(plan.left, zy),
      Offset(plan.size.width - plan.right, zy),
    ]);
  }
  if (m.split < m.last) {
    plan.strokes.add(plan.line(m.high, m.split, m.last));
    plan.strokes.add(plan.line(m.mid, m.split, m.last));
    plan.strokes.add(plan.line(m.low, m.split, m.last));
  }
}

/// Одна фраза для чтения с экрана вместо перечисления точек: сейчас, итог диапазоном, ожидаемое и минимум нижней границы.
String forecastSpeech(MoneyForecast r) {
  final low = r.scenarios[0];
  final mid = r.scenarios[1];
  final high = r.scenarios[2];
  final end = formatDayMonth(mid.series.last.date);
  final range = low.endBalance == high.endBalance
      ? formatWholeRubles(mid.endBalance)
      : 'от ${formatWholeRubles(low.endBalance)} до ${formatWholeRubles(high.endBalance)}';
  return 'График остатка на ${r.horizon} дней. Сейчас ${formatWholeRubles(r.balance!)}. '
      'На $end $range, ожидаемо ${formatWholeRubles(mid.endBalance)}. '
      'Минимум по осторожному сценарию ${formatWholeRubles(low.minBalance)}, ${formatDayMonth(low.minDate)}.';
}

/// Строка выбранного дня: дата и остаток трёх сценариев («30 дек: оптим. −4,8 · ожид. −5,1 · осторожн. −5,5 млн ₽»); при «Скрывать
/// суммы» только дата.
String selectedDayText(ForecastChartModel m, int day, {required bool hide}) {
  final date = formatShortDate(addDays(m.asOf, day));
  if (hide) return date;
  return '$date: оптим. ${m.shortValue(m.high[day])} · ожид. ${m.shortValue(m.mid[day])} · осторожн. ${m.shortValue(m.low[day])}$_nbsp${m.unit.label}';
}

/// График «Остаток по дням»: серая история слева, общий участок сценариев одной линией, дальше три линии разными штрихами и
/// полоса между крайними, красная зона ниже нуля, подписи шкалы, дат, концов линий, двух крупных оплат и минимума. Нажатие
/// показывает день под графиком. Сам холст вне семантики: график читается одной фразой ([forecastSpeech]).
class ForecastChart extends StatefulWidget {
  const ForecastChart({super.key, required this.report});

  final MoneyForecast report;

  @override
  State<ForecastChart> createState() => _ForecastChartState();
}

class _ForecastChartState extends State<ForecastChart> {
  int? _day;

  @override
  void didUpdateWidget(ForecastChart old) {
    super.didUpdateWidget(old);
    if (old.report != widget.report) _day = null;
  }

  void _select(int? day) {
    if (day == _day) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _day = day);
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final hide = AmountMaskScope.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final showText = scaler.scale(1) <= forecastChartTextScaleMax;
    final model = ForecastChartModel(report);
    final style = chartAxisStyle(context)
        .copyWith(color: context.chartColors.axisText);
    final p = context.palette;
    final c = context.chartColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showText && !hide)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              model.unit.label,
              key: const Key('money-chart-unit'),
              mask: false,
              style: style.copyWith(color: p.textSecondary),
            ),
          ),
        ChartSemantics(
          speech: forecastSpeech(report),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(
                constraints.maxWidth,
                236 + 30 * (math.min(scaler.scale(1), 2.0) - 1),
              );
              final plan = planForecastChart(
                model: model,
                size: size,
                style: style,
                scaler: scaler,
                hide: hide,
                showText: showText,
              );
              void pick(Offset o) => _select(plan.dayAt(o.dx));
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => pick(d.localPosition),
                onHorizontalDragUpdate: (d) => pick(d.localPosition),
                child: SizedBox(
                  key: const Key('money-forecast-range'),
                  width: size.width,
                  height: size.height,
                  child: ChartMotion(
                    dataKey: Object.hashAll([
                      widget.report.horizon,
                      ...model.mid,
                      ...model.high,
                      ...model.low,
                    ]),
                    builder: (context, progress) => RepaintBoundary(
                      child: CustomPaint(
                        painter: _Painter(
                          plan: plan,
                          selected: _day,
                          style: style,
                          scaler: scaler,
                          progress: progress,
                          colors: _Colors(
                            axis: c.axisText,
                            strong: Theme.of(context).colorScheme.onSurface,
                            muted: p.textSecondary,
                            high: c.scenarioHigh,
                            mid: c.scenarioMid,
                            low: c.scenarioLow,
                            danger: p.error,
                            history: c.axisText.withValues(alpha: 0.85),
                            card: c.marker,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        ScenarioLegend(report: report, model: model),
        const SizedBox(height: 8),
        _SelectedLine(model: model, day: _day, hide: hide),
      ],
    );
  }
}

/// Легенда под графиком: образец линии, название и значение на конце горизонта жирным, пояснение серым. Проценты берутся из
/// коэффициентов сервера, а не записаны в тексте.
class ScenarioLegend extends StatelessWidget {
  const ScenarioLegend({super.key, required this.report, required this.model});

  final MoneyForecast report;
  final ForecastChartModel model;

  static int percentOf(double multiplier) =>
      ((multiplier - 1) * 100).abs().round();

  @override
  Widget build(BuildContext context) {
    final c = context.chartColors;
    final low = report.scenarios[0];
    final mid = report.scenarios[1];
    final high = report.scenarios[2];
    final rows = [
      (
        'Оптимистичный',
        high.endBalance,
        'верхняя граница: поступления на ${percentOf(high.multiplier)}% выше обычных',
        c.scenarioHigh,
        LegendStyle.dashed,
        'optimistic',
      ),
      (
        'Ожидаемый',
        mid.endBalance,
        'самое вероятное значение: известные платежи и обычные поступления',
        c.scenarioMid,
        LegendStyle.short,
        'expected',
      ),
      (
        'Осторожный',
        low.endBalance,
        'нижняя граница: поступления на ${percentOf(low.multiplier)}% ниже обычных',
        c.scenarioLow,
        LegendStyle.dotted,
        'conservative',
      ),
    ];
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final r in rows)
          Padding(
            key: Key('money-legend-${r.$6}'),
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 8, right: 12),
                  child: CustomPaint(
                    size: const Size(36, 6),
                    painter: _SamplePainter(r.$4, r.$5),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${r.$1}: ${model.withUnit(r.$2)}',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        r.$3,
                        mask: false,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: context.palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

enum LegendStyle { dashed, short, dotted }

class _SamplePainter extends CustomPainter {
  _SamplePainter(this.color, this.style);

  final Color color;
  final LegendStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final pts = [
      Offset(0, size.height / 2),
      Offset(size.width, size.height / 2),
    ];
    _stroke(canvas, pts, color, style);
  }

  @override
  bool shouldRepaint(_SamplePainter old) =>
      old.color != color || old.style != style;
}

void _stroke(Canvas canvas, List<Offset> pts, Color color, LegendStyle style) {
  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..strokeJoin = StrokeJoin.round;
  switch (style) {
    case LegendStyle.dashed:
      _dashed(canvas, pts, paint, 8, 4);
    case LegendStyle.short:
      _dashed(canvas, pts, paint, 4, 3);
    case LegendStyle.dotted:
      paint
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2;
      _dashed(canvas, pts, paint, 1.5, 3.5);
  }
}

void _dashed(
  Canvas canvas,
  List<Offset> pts,
  Paint paint,
  double dash,
  double gap,
) {
  if (pts.length < 2) return;
  final path = Path()..addPolygon(pts, false);
  for (final metric in path.computeMetrics()) {
    var d = 0.0;
    while (d < metric.length) {
      final end = math.min(d + dash, metric.length);
      canvas.drawPath(metric.extractPath(d, end), paint);
      d = end + gap;
    }
  }
}

/// Строка под легендой: подсказка либо выбранный день. Высота постоянная по самому длинному тексту, чтобы экран не прыгал.
class _SelectedLine extends StatelessWidget {
  const _SelectedLine({
    required this.model,
    required this.day,
    required this.hide,
  });

  final ForecastChartModel model;
  final int? day;
  final bool hide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final texts = [
      forecastChartHint,
      for (var d = 0; d <= model.last; d++)
        selectedDayText(model, d, hide: hide),
    ];
    final shown = day == null ? forecastChartHint : texts[day! + 1];
    return LayoutBuilder(
      builder: (context, constraints) {
        var height = 0.0;
        for (final t in texts) {
          final p = TextPainter(
            text: TextSpan(
              text: context.masked(t),
              style: theme.textTheme.bodyMedium,
            ),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
          )..layout(maxWidth: constraints.maxWidth);
          height = math.max(height, p.height);
          p.dispose();
        }
        return ExcludeSemantics(
          child: SizedBox(
            key: const Key('money-chart-info'),
            height: height,
            width: double.infinity,
            child: Text(
              shown,
              style: day == null
                  ? theme.textTheme.bodyMedium?.copyWith(
                      color: context.palette.textSecondary,
                    )
                  : theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
            ),
          ),
        );
      },
    );
  }
}

class _Colors {
  const _Colors({
    required this.axis,
    required this.strong,
    required this.muted,
    required this.high,
    required this.mid,
    required this.low,
    required this.danger,
    required this.history,
    required this.card,
  });

  final Color axis, strong, muted, high, mid, low, danger, history, card;

  Color of(LabelRole role) => switch (role) {
    LabelRole.axis => axis,
    LabelRole.strong => strong,
    LabelRole.muted => muted,
    LabelRole.high => high,
    LabelRole.mid => mid,
    LabelRole.low => low,
    LabelRole.danger => danger,
  };
}

class _Painter extends CustomPainter {
  _Painter({
    required this.plan,
    required this.selected,
    required this.style,
    required this.scaler,
    required this.colors,
    this.progress = 1,
  });

  /// Ход появления от 0 до 1: рисунок выводится слева направо.
  final double progress;

  final ForecastChartPlan plan;
  final int? selected;
  final TextStyle style;
  final TextScaler scaler;
  final _Colors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final m = plan.model;
    final plot = plan.plot;
    canvas.save();
    canvas.clipRect(leftToRightReveal(plot, progress, size));
    // красная зона ниже нуля; без нуля в видимом диапазоне её нет
    if (m.zeroVisible) {
      final zy = plan.y(0);
      canvas.drawRect(
        Rect.fromLTRB(plot.left, zy, plot.right, plot.bottom),
        Paint()..color = colors.danger.withValues(alpha: 0.2),
      );
      _dashed(
        canvas,
        [Offset(plot.left, zy), Offset(plot.right, zy)],
        Paint()
          ..color = colors.axis
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
        6,
        4,
      );
    }
    // полоса между осторожным и оптимистичным после расхождения
    if (m.split < m.last) {
      final band = Path()
        ..addPolygon([
          for (var d = m.split; d <= m.last; d++)
            Offset(plan.x(d), plan.y(m.high[d])),
          for (var d = m.last; d >= m.split; d--)
            Offset(plan.x(d), plan.y(m.low[d])),
        ], true);
      canvas.drawPath(
        band,
        Paint()..color = colors.mid.withValues(alpha: 0.14),
      );
    }
    // история
    if (m.historyPoints.isNotEmpty) {
      canvas.drawPath(
        Path()..addPolygon(plan.strokes.first, false),
        Paint()
          ..color = colors.history
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round,
      );
    }
    // «сегодня»: пунктир
    final tx = plan.x(0);
    _dashed(
      canvas,
      [Offset(tx, plot.top), Offset(tx, plot.bottom)],
      Paint()
        ..color = colors.axis
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
      3,
      3,
    );
    // общий участок и три линии сценариев
    final commonPaint = Paint()
      ..color = colors.mid
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      Path()..addPolygon(plan.line(m.mid, 0, m.split), false),
      commonPaint,
    );
    if (m.split < m.last) {
      _stroke(
        canvas,
        plan.line(m.high, m.split, m.last),
        colors.high,
        LegendStyle.dashed,
      );
      _stroke(
        canvas,
        plan.line(m.mid, m.split, m.last),
        colors.mid,
        LegendStyle.short,
      );
      _stroke(
        canvas,
        plan.line(m.low, m.split, m.last),
        colors.low,
        LegendStyle.dotted,
      );
    }
    canvas.drawCircle(
      Offset(tx, plan.y(m.mid.first)),
      3.5,
      Paint()..color = colors.mid,
    );
    // минимум
    final leader = plan.minLeader;
    if (leader != null) {
      canvas.drawLine(
        leader.$1,
        leader.$2,
        Paint()
          ..color = colors.danger.withValues(alpha: 0.7)
          ..strokeWidth = 1,
      );
    }
    final dot = plan.minDot;
    if (dot != null) {
      canvas.drawCircle(dot, 4, Paint()..color = colors.danger);
      canvas.drawCircle(
        dot,
        4,
        Paint()
          ..color = colors.card
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
    // подписи
    for (final l in plan.labels) {
      final bold =
          l.kind == LabelKind.eventTitle || l.kind == LabelKind.minimum;
      final p = TextPainter(
        text: TextSpan(
          text: l.text,
          style: style.copyWith(
            color: colors.of(l.role),
            fontWeight: bold || l.kind == LabelKind.end
                ? FontWeight.w600
                : null,
          ),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      p.paint(canvas, l.rect.topLeft);
      p.dispose();
    }
    // выбранный день
    final sel = selected;
    if (sel != null) {
      final sx = plan.x(sel);
      canvas.drawLine(
        Offset(sx, plot.top),
        Offset(sx, plot.bottom),
        Paint()
          ..color = colors.strong
          ..strokeWidth = 1.2,
      );
      for (final (values, color) in [
        (m.high, colors.high),
        (m.mid, colors.mid),
        (m.low, colors.low),
      ]) {
        final o = Offset(sx, plan.y(values[sel]));
        canvas.drawCircle(o, 3.5, Paint()..color = color);
        canvas.drawCircle(
          o,
          3.5,
          Paint()
            ..color = colors.card
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Painter old) =>
      old.progress != progress ||
      old.plan != plan ||
      old.selected != selected ||
      old.colors != colors;
}
