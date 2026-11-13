import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/format/compact_money.dart';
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
    label: spoken,
    excludeSemantics: true,
    child: child,
  );
}

TextStyle _axisStyle(BuildContext context) =>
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

/// Холст линии: без семантики, высота растёт с масштабом шрифта до предела.
class LineChartView extends StatelessWidget {
  const LineChartView({
    super.key,
    required this.values,
    required this.labels,
    required this.partialLast,
    required this.unit,
    this.showEndValues = false,
    this.showAxis = true,
    this.zeroBased = false,
  });

  final List<int?> values;
  final List<String> labels;
  final bool partialLast;
  final AxisUnit unit;
  final bool showEndValues;
  final bool showAxis;

  /// Ось всегда содержит ноль (прибыль).
  final bool zeroBased;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) => ExcludeSemantics(
        child: RepaintBoundary(
          child: SizedBox(
            width: constraints.maxWidth,
            height: chartHeight(scaler.scale(1)),
            child: CustomPaint(
              painter: LineChartPainter(
                values: values,
                labels: labels,
                partialLast: partialLast,
                textScaler: scaler,
                labelStyle: _axisStyle(context),
                unit: unit,
                showEndValues: showEndValues,
                showAxis: showAxis,
                zeroBased: zeroBased,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Холст столбцов: без семантики.
class BarChartView extends StatelessWidget {
  const BarChartView({
    super.key,
    required this.groups,
    required this.colors,
    required this.unit,
    this.showValues = false,
  });

  final List<BarGroup> groups;
  final List<Color> colors;
  final AxisUnit unit;
  final bool showValues;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) => ExcludeSemantics(
        child: RepaintBoundary(
          child: SizedBox(
            width: constraints.maxWidth,
            height: chartHeight(scaler.scale(1)),
            child: CustomPaint(
              painter: BarChartPainter(
                groups: groups,
                colors: colors,
                textScaler: scaler,
                labelStyle: _axisStyle(context),
                unit: unit,
                showValues: showValues,
              ),
            ),
          ),
        ),
      ),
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
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      height: 16,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: ChartColors.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          for (final s in segments)
            Expanded(
              flex: s.flex < 1 ? 1 : s.flex,
              child: ColoredBox(
                color: s.color,
                child: const SizedBox(height: double.infinity),
              ),
            ),
        ],
      ),
    ),
  );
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
                      border: Border.all(color: ChartColors.outline),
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
      label: title,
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
              const Icon(
                Icons.chevron_right_rounded,
                size: 24,
                color: AppColors.accent,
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
      decoration: cardDecoration(),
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
