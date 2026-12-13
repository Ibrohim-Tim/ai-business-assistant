import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';

import '../../../app/masked_text.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/compact_money.dart';
import '../../charts/ui/chart_colors.dart';
import '../../charts/ui/chart_widgets.dart' show ChartSemantics, chartAxisStyle;
import '../data/money_models.dart';
import '../domain/money_view.dart';

/// Сколько дней истории рисуется слева от «Сегодня».
const int forecastHistoryDays = 14;

/// Подписи на самом графике (шкала, даты, события) показываются до этого масштаба шрифта; крупнее остаётся линия и строка со
/// значением выбранного дня под графиком.
const double forecastChartTextScaleMax = 2.0;

const String forecastChartHint =
    'Нажмите на график, чтобы увидеть остаток на день';
const String forecastLegend =
    'Линия — ожидаемый остаток, полоса — от осторожного до оптимистичного сценария.';
const String forecastZeroLabel = '0 ₽: ниже этой линии минус';

/// График прогноза: история серой тонкой линией слева, полоса сценариев и линия ожидаемого остатка справа, отметка «Сегодня»,
/// ноль только если он в видимом диапазоне, подписи шкалы и дат, самые крупные события с подписями. Нажатие и движение по
/// графику показывают день под графиком. Сам холст вне семантики: график читается одной фразой ([forecastSpeech]).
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
    final scale = model.scale;
    final selected = _day;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showText && !hide)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              scale.unit.label,
              mask: false,
              style: style.copyWith(color: context.palette.textSecondary),
            ),
          ),
        ChartSemantics(
          speech: forecastSpeech(report),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(
                constraints.maxWidth,
                190 + 30 * (math.min(scaler.scale(1), 2.0) - 1),
              );
              final layout = _Layout(
                size: size,
                model: model,
                style: style,
                scaler: scaler,
                showText: showText,
                hide: hide,
              );
              void pick(Offset p) => _select(layout.dayAt(p.dx));
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => pick(d.localPosition),
                onHorizontalDragUpdate: (d) => pick(d.localPosition),
                child: SizedBox(
                  key: const Key('money-forecast-range'),
                  width: size.width,
                  height: size.height,
                  child: CustomPaint(
                    painter: _Painter(
                      layout: layout,
                      selected: selected,
                      accent: context.palette.accent,
                      grid: context.chartColors.grid,
                      zero: context.chartColors.outline,
                      history: context.chartColors.axisText,
                      marker: context.chartColors.expense,
                      card: context.chartColors.marker,
                      lineWidth: context.chartColors.lineWidth,
                      textColor: context.chartColors.axisText,
                      strongText: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        _SelectedLine(report: report, day: selected),
        const SizedBox(height: 6),
        const Text(forecastLegend, mask: false),
      ],
    );
  }
}

/// Строка под графиком: выбранный день диапазоном и ожидаемым значением либо подсказка. Высота постоянная по самому длинному
/// тексту, чтобы график не прыгал.
class _SelectedLine extends StatelessWidget {
  const _SelectedLine({required this.report, required this.day});

  final MoneyForecast report;
  final int? day;

  @override
  Widget build(BuildContext context) {
    final texts = [forecastChartHint, ...selectedDayTexts(report)];
    final shown = day == null ? forecastChartHint : texts[day! + 1];
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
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

/// «29 окт: от 1,38 млн ₽ до 2,41 млн ₽, ожидаемо 1,90 млн ₽» для каждого дня прогноза (0…горизонт).
List<String> selectedDayTexts(MoneyForecast r) {
  final low = r.scenarios[0].series;
  final mid = r.scenarios[1].series;
  final high = r.scenarios[2].series;
  return [
    for (var i = 0; i < mid.length; i++)
      low[i].balance == high[i].balance
          ? '${formatShortDate(mid[i].date)}: ${formatCompactRubles(mid[i].balance)}'
          : '${formatShortDate(mid[i].date)}: ${formatCompactRange(low[i].balance, high[i].balance).toLowerCase()}, ожидаемо ${formatCompactRubles(mid[i].balance)}',
  ];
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

/// Вторая строка подписи события на графике: дата и сумма со знаком «минус»; при «Скрывать суммы» только дата.
String eventCaption(ForecastEvent e, {required bool hide}) => hide
    ? formatShortDate(e.date)
    : '${formatShortDate(e.date)} · \u2212${formatCompactRubles(e.amount)}';

/// Подписи шкалы по делениям; при «Скрывать суммы» шкалы нет вовсе.
List<String> tickLabels(ForecastChartModel model, {required bool hide}) =>
    hide ? const [] : [for (final t in model.ticks) model.scale.format(t)];

/// Данные графика: ряды в днях от даты данных (отрицательные — история), границы шкалы по делениям.
class ForecastChartModel {
  ForecastChartModel(MoneyForecast r) {
    final asOf = r.asOf!;
    for (final p in r.history) {
      final d = daysBetween(asOf, p.date);
      if (d < 0 && d >= -forecastHistoryDays) historyPoints.add((d, p.balance));
    }
    historyPoints.sort((a, b) => a.$1.compareTo(b.$1));
    first = historyPoints.isEmpty ? 0 : historyPoints.first.$1;
    last = r.horizon;
    low = r.scenarios[0].series.map((p) => p.balance).toList();
    mid = r.scenarios[1].series.map((p) => p.balance).toList();
    high = r.scenarios[2].series.map((p) => p.balance).toList();
    final values = [...historyPoints.map((p) => p.$2), ...low, ...mid, ...high];
    ticks = axisTicks(
      minKopecks: values.reduce(math.min),
      maxKopecks: values.reduce(math.max),
    );
    scale = axisScaleFor(ticks);
    startDate = historyPoints.isEmpty ? asOf : addDays(asOf, first);
    asOfDate = asOf;
    endDate = r.scenarios[1].series.last.date;
    marks = largestEvents(r.events, 2);
    events = r.events;
    this.asOf = asOf;
  }

  final List<(int, int)> historyPoints = [];
  late final int first, last;
  late final List<int> low, mid, high;
  late final List<int> ticks;
  late final AxisScale scale;
  late final CalendarDate startDate, asOfDate, endDate, asOf;
  late final List<ForecastEvent> marks;
  late final List<ForecastEvent> events;

  int get yMin => ticks.first;
  int get yMax => ticks.last;
  bool get zeroVisible => yMin <= 0 && yMax >= 0;
}

/// Геометрия графика: общая для рисования и для нажатия, поэтому точка под пальцем совпадает с нарисованной.
class _Layout {
  _Layout({
    required this.size,
    required this.model,
    required this.style,
    required this.scaler,
    required this.showText,
    required this.hide,
  }) {
    var labelWidth = 0.0;
    if (showText) {
      for (final text in tickLabels(model, hide: hide)) {
        final p = _paint(text);
        labelWidth = math.max(labelWidth, p.width);
        p.dispose();
      }
    }
    left = labelWidth == 0 ? 6 : labelWidth + 8;
    right = 10;
    top = showText ? 20 + style.fontSize! * (scaler.scale(1) - 1) : 6;
    bottom = showText ? 12 + style.fontSize! * scaler.scale(1) * 1.25 : 6;
  }

  final Size size;
  final ForecastChartModel model;
  final TextStyle style;
  final TextScaler scaler;
  final bool showText;
  final bool hide;
  late final double left, right, top, bottom;

  double get plotW => size.width - left - right;
  double get plotH => size.height - top - bottom;

  double x(num day) =>
      left + (day - model.first) / (model.last - model.first) * plotW;
  double y(int value) =>
      top + (model.yMax - value) / (model.yMax - model.yMin) * plotH;

  /// Ближайший день прогноза (0…горизонт) под горизонтальной координатой.
  int dayAt(double dx) {
    final day = model.first + (dx - left) / plotW * (model.last - model.first);
    return day.round().clamp(0, model.last);
  }

  TextPainter _paint(
    String text, {
    TextStyle? s,
    double? maxWidth,
    int maxLines = 1,
  }) {
    final p = TextPainter(
      text: TextSpan(text: text, style: s ?? style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: maxLines,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth ?? double.infinity);
    return p;
  }
}

class _Painter extends CustomPainter {
  _Painter({
    required this.layout,
    required this.selected,
    required this.accent,
    required this.grid,
    required this.zero,
    required this.history,
    required this.marker,
    required this.card,
    required this.lineWidth,
    required this.textColor,
    required this.strongText,
  });

  final _Layout layout;
  final int? selected;
  final Color accent, grid, zero, history, marker, card, textColor, strongText;
  final double lineWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final m = layout.model;
    final l = layout;
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 0.6;
    final tickTexts = tickLabels(m, hide: l.hide);
    for (var i = 0; i < m.ticks.length; i++) {
      final t = m.ticks[i];
      canvas.drawLine(
        Offset(l.left, l.y(t)),
        Offset(size.width - l.right, l.y(t)),
        gridPaint,
      );
      if (l.showText && tickTexts.isNotEmpty) {
        final p = l._paint(tickTexts[i]);
        p.paint(canvas, Offset(l.left - 6 - p.width, l.y(t) - p.height / 2));
        p.dispose();
      }
    }
    if (m.zeroVisible) {
      canvas.drawLine(
        Offset(l.left, l.y(0)),
        Offset(size.width - l.right, l.y(0)),
        Paint()
          ..color = zero
          ..strokeWidth = 1.4,
      );
      if (l.showText) {
        final p = l._paint(
          forecastZeroLabel,
          s: l.style.copyWith(color: strongText),
          maxWidth: l.plotW * 0.8,
        );
        final above = l.y(0) - p.height - 2 >= l.top + 2;
        final at = Offset(
          l.left + 4,
          above ? l.y(0) - p.height - 2 : l.y(0) + 2,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(at.dx - 3, at.dy - 1, p.width + 6, p.height + 2),
            const Radius.circular(4),
          ),
          Paint()..color = card.withValues(alpha: 0.92),
        );
        p.paint(canvas, at);
        p.dispose();
      }
    }

    Path line(List<int> values) => Path()
      ..addPolygon([
        for (var d = 0; d < values.length; d++) Offset(l.x(d), l.y(values[d])),
      ], false);
    final band = Path()
      ..addPolygon([
        for (var d = 0; d < m.high.length; d++) Offset(l.x(d), l.y(m.high[d])),
        for (var d = m.low.length - 1; d >= 0; d--)
          Offset(l.x(d), l.y(m.low[d])),
      ], true);
    canvas.drawPath(band, Paint()..color = accent.withValues(alpha: 0.22));

    if (m.historyPoints.isNotEmpty) {
      final hist = Path()
        ..addPolygon([
          for (final p in m.historyPoints) Offset(l.x(p.$1), l.y(p.$2)),
          Offset(l.x(0), l.y(m.mid.first)),
        ], false);
      canvas.drawPath(
        hist,
        Paint()
          ..color = history.withValues(alpha: 0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }
    canvas.drawPath(
      line(m.mid),
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = lineWidth,
    );

    // «Сегодня»: пунктир и подпись.
    final todayX = l.x(0);
    for (var yy = l.top; yy < size.height - l.bottom; yy += 6) {
      canvas.drawLine(
        Offset(todayX, yy),
        Offset(todayX, math.min(yy + 3, size.height - l.bottom)),
        Paint()
          ..color = textColor
          ..strokeWidth = 1,
      );
    }
    if (l.showText) {
      final p = l._paint('Сегодня', s: l.style.copyWith(color: strongText));
      final dx = (todayX - p.width / 2).clamp(0, size.width - p.width);
      p.paint(canvas, Offset(dx.toDouble(), 0));
      p.dispose();
    }

    // Подписи дат по оси: начало истории, сегодня, середина и конец прогноза (реальные точки ряда).
    if (l.showText) {
      final days = <int>{m.first, 0, m.last ~/ 2, m.last}.toList()..sort();
      var prevEnd = -1.0;
      for (final d in days) {
        final date = addDays(m.asOf, d);
        final p = l._paint(formatShortDate(date));
        var dx = (l.x(d) - p.width / 2).clamp(0.0, size.width - p.width);
        if (dx < prevEnd + 4) {
          p.dispose();
          continue;
        }
        p.paint(canvas, Offset(dx, size.height - l.bottom + 6));
        prevEnd = dx + p.width;
        p.dispose();
      }
    }

    // События: точка на линии ожидаемого остатка; две самые крупные подписаны (кому, дата, сумма).
    for (final e in m.events) {
      final d = daysBetween(m.asOf, e.date);
      if (d < 0 || d >= m.mid.length) continue;
      final big = m.marks.contains(e);
      canvas.drawCircle(
        Offset(l.x(d), l.y(m.mid[d])),
        big ? 4 : 2.5,
        Paint()..color = marker,
      );
      canvas.drawCircle(
        Offset(l.x(d), l.y(m.mid[d])),
        big ? 4 : 2.5,
        Paint()
          ..color = card
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
    if (l.showText) {
      // Подписи крупных платежей лежат рядами у верхнего края области рисования, от точки к подписи идёт тонкая линия: подписи не
      // налезают ни на линию остатка, ни друг на друга (вторая уходит на ряд ниже, если первая занимает то же место по ширине).
      final placed = <Rect>[];
      for (final e in m.marks) {
        final d = daysBetween(m.asOf, e.date);
        if (d < 0 || d >= m.mid.length) continue;
        final who = l._paint(e.label, maxWidth: l.plotW * 0.45);
        final what = l._paint(
          eventCaption(e, hide: l.hide),
          s: l.style.copyWith(color: strongText),
          maxWidth: l.plotW * 0.55,
        );
        final w = math.max(who.width, what.width);
        final h = who.height + what.height;
        final px = l.x(d);
        final py = l.y(m.mid[d]);
        final dx = (px > l.left + l.plotW / 2 ? px - w - 6 : px + 6)
            .clamp(l.left, size.width - l.right - w)
            .toDouble();
        var dy = l.top + 2;
        var rect = Rect.fromLTWH(dx - 3, dy - 1, w + 6, h + 2);
        while (placed.any((r) => r.overlaps(rect)) &&
            rect.bottom + h < size.height - l.bottom) {
          dy = rect.bottom + 3;
          rect = Rect.fromLTWH(dx - 3, dy - 1, w + 6, h + 2);
        }
        placed.add(rect);
        canvas.drawLine(
          Offset(px, py),
          Offset(px, math.min(rect.bottom, py)),
          Paint()
            ..color = textColor.withValues(alpha: 0.6)
            ..strokeWidth = 0.8,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(4)),
          Paint()..color = card.withValues(alpha: 0.92),
        );
        who.paint(canvas, Offset(dx, dy));
        what.paint(canvas, Offset(dx, dy + who.height));
        who.dispose();
        what.dispose();
      }
    }

    final sel = selected;
    if (sel != null) {
      final sx = l.x(sel);
      canvas.drawLine(
        Offset(sx, l.top),
        Offset(sx, size.height - l.bottom),
        Paint()
          ..color = strongText
          ..strokeWidth = 1.2,
      );
      for (final values in [m.low, m.mid, m.high]) {
        canvas.drawCircle(
          Offset(sx, l.y(values[sel])),
          3.5,
          Paint()..color = accent,
        );
        canvas.drawCircle(
          Offset(sx, l.y(values[sel])),
          3.5,
          Paint()
            ..color = card
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Painter old) =>
      old.layout.model != layout.model ||
      old.selected != selected ||
      old.layout.size != layout.size ||
      old.layout.hide != layout.hide ||
      old.accent != accent ||
      old.grid != grid ||
      old.zero != zero ||
      old.history != history ||
      old.marker != marker ||
      old.card != card ||
      old.textColor != textColor;
}
