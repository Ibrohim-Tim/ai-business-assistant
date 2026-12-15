import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart' show HapticFeedback;

import '../../../app/masked_text.dart';

import '../../../app/theme.dart';
import '../../../app/ui/chart_motion.dart';
import 'chart_colors.dart';
import 'chart_layout.dart';
import 'chart_painters.dart';
import 'charts_messages.dart';

/// Идентификатор узла семантики карточки графика. По нему слой 5 на симуляторе пропускает пиксельную проверку контраста
/// этого узла (в его прямоугольнике лежит картинка графика, а не подпись) и считает контраст по цветам (`support/chart_checks.dart`).
const String chartSemanticsId = 'app-chart-card';

/// Подпись карточки для чтения вслух: одна строка `speech_text` с сервера; всё, что внутри (холст, подписи, легенда, список),
/// из дерева семантики исключено и не читается второй раз. Заголовок карточки и кнопка «Повторить» лежат снаружи.
///
/// [note] — пометка, которая видна на графике, но не входит в `speech_text` сервера («Шкала не с нуля»): она дописывается в конец
/// подписи, чтобы читалась и с экрана (сама пометка внутри исключена, как и всё остальное).
class ChartSemantics extends StatelessWidget {
  const ChartSemantics({
    super.key,
    required this.speech,
    required this.child,
    this.note,
  });

  final String speech;
  final Widget child;
  final String? note;

  /// Подпись узла: строка сервера и, если есть, пометка с точкой.
  String get spoken => note == null ? speech : '$speech $note.';

  @override
  Widget build(BuildContext context) => Semantics(
    identifier: chartSemanticsId,
    container: true,
    label: context.masked(spoken),
    excludeSemantics: true,
    child: child,
  );
}

/// Стиль подписей осей графика (тот же у рисования и у вычисления положения точек).
TextStyle chartAxisStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodySmall!
        .copyWith(fontSize: chartLabelFontSize);

/// График или список значений по чистой функции [choosePresentation] (ширина колонки, масштаб шрифта, число точек).
class ChartOrList extends StatelessWidget {
  const ChartOrList({
    super.key,
    required this.points,
    required this.chart,
    required this.list,
    this.labelChars = 4,
  });

  final int points;
  final int labelChars;
  final WidgetBuilder chart;
  final WidgetBuilder list;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final presentation = choosePresentation(
        width: constraints.maxWidth,
        textScale: scale,
        points: points,
        labelChars: labelChars,
      );
      return presentation == ChartPresentation.chart
          ? chart(context)
          : list(context);
    },
  );
}

/// Холст линии: без семантики, высота растёт с масштабом шрифта до предела. Нажатие и горизонтальное движение выбирают ближайшую
/// точку ([onTapIndex], [onDragIndex]); вертикальная прокрутка списка не перехватывается (слушаются только нажатие и
/// горизонтальный жест). Шкала оси и единица считаются из самих значений (`axisScaleFor`), единицу подписывает карточка.
class LineChartView extends StatelessWidget {
  const LineChartView({
    super.key,
    required this.values,
    required this.labels,
    required this.partialLast,
    this.showEndValues = false,
    this.showAxis = true,
    this.zeroBased = false,
    this.selectedIndex,
    this.onTapIndex,
    this.onDragIndex,
  });

  final List<int?> values;
  final List<String> labels;
  final bool partialLast;
  final bool showEndValues;
  final bool showAxis;

  /// Ось всегда содержит ноль (прибыль).
  final bool zeroBased;
  final int? selectedIndex;
  final ValueChanged<int>? onTapIndex;
  final ValueChanged<int>? onDragIndex;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final style = chartAxisStyle(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, chartHeight(scaler.scale(1)));
        int indexAt(double x) => nearestLineIndex(
          x: x,
          plot: lineChartLayout(
            size: size,
            values: values,
            textScaler: scaler,
            labelStyle: style.copyWith(color: context.chartColors.axisText),
            showAxis: showAxis,
            zeroBased: zeroBased,
          ).geometry.plot,
          count: values.length,
        );
        return ExcludeSemantics(
          child: RepaintBoundary(
            child: GestureDetector(
              key: const Key('chart-area'),
              behavior: HitTestBehavior.opaque,
              onTapUp: onTapIndex == null
                  ? null
                  : (d) => onTapIndex!(indexAt(d.localPosition.dx)),
              onHorizontalDragStart: onDragIndex == null
                  ? null
                  : (d) => onDragIndex!(indexAt(d.localPosition.dx)),
              onHorizontalDragUpdate: onDragIndex == null
                  ? null
                  : (d) => onDragIndex!(indexAt(d.localPosition.dx)),
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: ChartMotion(
                  dataKey: Object.hashAll([...values, ...labels]),
                  builder: (context, progress) => CustomPaint(
                    painter: LineChartPainter(
                      values: values,
                      labels: labels,
                      partialLast: partialLast,
                      textScaler: scaler,
                      labelStyle: style,
                      palette: context.chartColors,
                      showEndValues: showEndValues,
                      hideAmounts: AmountMaskScope.of(context),
                      showAxis: showAxis,
                      zeroBased: zeroBased,
                      selectedIndex: selectedIndex,
                      progress: progress,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Холст столбцов: без семантики. Нажатие выбирает группу, зона группы — всё её место до границы соседней (шире видимого
/// столбца); горизонтальное движение тоже выбирает группу под пальцем.
class BarChartView extends StatelessWidget {
  const BarChartView({
    super.key,
    required this.groups,
    required this.colors,
    this.showValues = false,
    this.showAxis = true,
    this.selectedIndex,
    this.onTapIndex,
    this.onDragIndex,
  });

  final List<BarGroup> groups;
  final List<Color> colors;
  final bool showValues;
  final bool showAxis;
  final int? selectedIndex;
  final ValueChanged<int>? onTapIndex;
  final ValueChanged<int>? onDragIndex;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final style = chartAxisStyle(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, chartHeight(scaler.scale(1)));
        int indexAt(double x) => barGroupIndexAt(
          x: x,
          plot: barChartLayout(
            size: size,
            groups: [for (final g in groups) g.values],
            textScaler: scaler,
            labelStyle: style.copyWith(color: context.chartColors.axisText),
            showAxis: showAxis,
          ).geometry.plot,
          count: groups.length,
        );
        return ExcludeSemantics(
          child: RepaintBoundary(
            child: GestureDetector(
              key: const Key('chart-area'),
              behavior: HitTestBehavior.opaque,
              onTapUp: onTapIndex == null
                  ? null
                  : (d) => onTapIndex!(indexAt(d.localPosition.dx)),
              onHorizontalDragStart: onDragIndex == null
                  ? null
                  : (d) => onDragIndex!(indexAt(d.localPosition.dx)),
              onHorizontalDragUpdate: onDragIndex == null
                  ? null
                  : (d) => onDragIndex!(indexAt(d.localPosition.dx)),
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: ChartMotion(
                  dataKey: Object.hashAll([
                    for (final g in groups) ...[g.label, ...g.values],
                  ]),
                  builder: (context, progress) => CustomPaint(
                    painter: BarChartPainter(
                      groups: groups,
                      colors: colors,
                      textScaler: scaler,
                      labelStyle: style,
                      palette: context.chartColors,
                      showValues: showValues,
                      hideAmounts: AmountMaskScope.of(context),
                      showAxis: showAxis,
                      selectedIndex: selectedIndex,
                      progress: progress,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Строка со значением выбранной точки над графиком и сам выбор. Высота строки фиксирована: она равна высоте самого длинного из
/// всех текстов (и подсказки) при текущей ширине и масштабе шрифта, поэтому ничего не прыгает и не обрезается. Текст точный,
/// без округления. Нажатие по уже выбранной точке снимает выбор, движение по графику только переключает. При смене точки
/// лёгкий `selectionClick`. Выбор сбрасывается, когда меняется набор текстов (другой период, другие данные).
/// В дереве семантики строки нет: карточка читается одной подписью `speech_text`, таблица значений лежит отдельно.
class ChartPointSelector extends StatefulWidget {
  const ChartPointSelector({
    super.key,
    required this.texts,
    required this.builder,
    this.resetKey,
  });

  /// По тексту на каждую точку (группу) графика.
  final List<String> texts;

  /// Выбор сбрасывается, когда меняется этот ключ (выбранный период 3/6/12 месяцев), даже если данные пришли в тот же кадр и
  /// виджет не успел пересоздаться; тексты сравниваются отдельно (другие данные — другой выбор).
  final Object? resetKey;
  final Widget Function(
    BuildContext context,
    int? selected,
    ValueChanged<int> onTap,
    ValueChanged<int> onDrag,
  )
  builder;

  @override
  State<ChartPointSelector> createState() => _ChartPointSelectorState();
}

class _ChartPointSelectorState extends State<ChartPointSelector> {
  int? _selected;

  @override
  void didUpdateWidget(ChartPointSelector old) {
    super.didUpdateWidget(old);
    if (old.resetKey != widget.resetKey ||
        !listEquals(old.texts, widget.texts)) {
      _selected = null;
    }
  }

  void _select(int? index) {
    if (index == _selected) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _selected = index);
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected != null && _selected! < widget.texts.length
        ? _selected
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _InfoLine(
          key: const Key('chart-info'),
          text: selected == null ? chartSelectHint : widget.texts[selected],
          all: [chartSelectHint, ...widget.texts],
          placeholder: selected == null,
        ),
        const SizedBox(height: 4),
        widget.builder(
          context,
          selected,
          (i) => _select(i == _selected ? null : i),
          (i) => _select(i),
        ),
      ],
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({
    super.key,
    required this.text,
    required this.all,
    required this.placeholder,
  });

  final String text;

  /// Подсказка и тексты всех точек: по ним считается высота строки.
  final List<String> all;
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hintStyle = theme.subtitle;
    final valueStyle = theme.textTheme.bodyMedium?.copyWith(
      fontWeight: FontWeight.w600,
    );
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // высота — по самому высокому из текстов в СВОЁМ стиле (подсказка — подсказочным, значения — выделенным), поэтому она
        // одна и та же с подсказкой и с любой выбранной точкой
        var height = 0.0;
        for (var i = 0; i < all.length; i++) {
          final painter = TextPainter(
            text: TextSpan(
              text: all[i],
              style: i == 0 ? hintStyle : valueStyle,
            ),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
          )..layout(maxWidth: constraints.maxWidth);
          if (painter.height > height) height = painter.height;
          painter.dispose();
        }
        return ExcludeSemantics(
          child: SizedBox(
            height: height,
            width: double.infinity,
            child: Text(text, style: placeholder ? hintStyle : valueStyle),
          ),
        );
      },
    );
  }
}

/// Строка списка значений: подпись и одна или несколько строк значений (суммы не переносятся, а уменьшаются).
class ValueRow {
  const ValueRow(this.label, this.lines);

  final String label;
  final List<String> lines;
}

/// Список значений вместо графика (крупный шрифт или нехватка места): каждая запись — подпись и значения друг под другом.
class ValueRows extends StatelessWidget {
  const ValueRows({super.key, required this.rows});

  final List<ValueRow> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < rows.length; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(rows[i].label, style: theme.textTheme.titleSmall),
                for (final line in rows[i].lines)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(line, style: theme.textTheme.bodyMedium),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Сегмент составной полосы: доля (целое, пропорция), цвет и признак рамки.
class BarSegment {
  const BarSegment(this.flex, this.color);

  final int flex;
  final Color color;
}

/// Составная полоса (статьи расходов, возраст долгов): сегменты по доле, у каждого тонкая тёмная рамка (светлые оттенки
/// иначе не отличить от фона), без семантики.
class SegmentedBar extends StatelessWidget {
  const SegmentedBar({super.key, required this.segments});

  final List<BarSegment> segments;

  @override
  Widget build(BuildContext context) {
    final palette = context.chartColors;
    return ExcludeSemantics(
      child: Container(
        height: 16,
        decoration: BoxDecoration(
          // Под зазорами цвет карточки: сегменты на тёмной теме разделены полосой 2 pt, а не только оттенком.
          color: palette.marker,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: palette.outline),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            for (var i = 0; i < segments.length; i++) ...[
              if (i > 0 && palette.segmentGap > 0)
                SizedBox(
                  key: ValueKey('segment-gap-$i'),
                  width: palette.segmentGap,
                ),
              Expanded(
                flex: segments[i].flex < 1 ? 1 : segments[i].flex,
                child: ColoredBox(
                  color: segments[i].color,
                  child: const SizedBox(height: double.infinity),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Строка легенды: цветной квадрат с рамкой, название и сумма. В одну строку, если помещается (название слева, сумма справа);
/// на крупном шрифте сумма переходит на следующую строку, а название переносится по словам и не сжимается до узкой колонки
/// (иначе слова рвутся посреди слова). Сумма не переносится, а при нехватке места уменьшается.
class LegendRow extends StatelessWidget {
  const LegendRow({
    super.key,
    required this.color,
    required this.label,
    required this.value,
  });

  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: LayoutBuilder(
        builder: (context, constraints) => Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 2,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: context.chartColors.outline),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(child: Text(label, style: theme.textTheme.bodyMedium)),
              ],
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  value,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Подпись над графиком: единица оси («млн ₽») и рядом пометка «Шкала не с нуля», только когда ось усечена (на крупном шрифте
/// переносится на следующую строку, слова не рвутся).
class AxisCaption extends StatelessWidget {
  const AxisCaption({
    super.key,
    required this.unitLabel,
    required this.truncated,
  });

  final String unitLabel;
  final bool truncated;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).subtitle;
    return Wrap(
      spacing: 12,
      runSpacing: 2,
      children: [
        Text(unitLabel, style: style),
        if (truncated)
          Text(axisNotZeroNote, key: const Key('axis-note'), style: style),
      ],
    );
  }
}

/// Рамка карточки раздела: заголовок (как заголовок для чтения с экрана), содержимое.
///
/// [onOpen]: карточка ведёт в деталь (макет: шеврон справа от заголовка). Вся строка заголовка — кнопка с областью нажатия не
/// меньше 48; для чтения с экрана это заголовок и кнопка с подсказкой «Открыть подробности». Подпись карточки для чтения
/// вслух ([ChartSemantics]) лежит отдельно: переход её не склеивает.
class ChartCardFrame extends StatelessWidget {
  const ChartCardFrame({
    super.key,
    required this.title,
    required this.children,
    this.onOpen,
    this.openKey,
  });

  final String title;
  final List<Widget> children;
  final VoidCallback? onOpen;
  final Key? openKey;

  Widget _titleRow(BuildContext context, ThemeData theme) {
    final text = Text(
      title,
      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    );
    if (onOpen == null) {
      return Semantics(container: true, header: true, child: text);
    }
    return Semantics(
      container: true,
      header: true,
      button: true,
      hint: openDetailHint,
      onTap: onOpen,
      excludeSemantics: true,
      label: context.masked(title),
      child: InkWell(
        key: openKey,
        onTap: onOpen,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(child: text),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 24,
                color: context.palette.accent,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _titleRow(context, theme),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }
}
