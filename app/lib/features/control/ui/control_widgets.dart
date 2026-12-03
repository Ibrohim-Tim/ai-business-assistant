import 'package:flutter/material.dart' hide Text;

import '../../../app/masked_text.dart';

import '../../../app/theme.dart';
import '../../../core/format/money.dart';
import '../../charts/ui/chart_colors.dart';
import '../../expenses/ui/expenses_widgets.dart' show isLargeText;
import '../data/control_models.dart';
import 'control_messages.dart';

/// Значок и цвета важности: смысл несут и слово, и значок, и цвет.
({IconData icon, Color fg, Color bg}) importanceStyle(
  BuildContext context,
  Importance i,
) {
  final p = context.palette;
  return switch (i) {
    Importance.important => (
      icon: Icons.priority_high_rounded,
      fg: p.alertText,
      bg: p.alertBackground,
    ),
    Importance.attention => (
      icon: Icons.warning_amber_rounded,
      fg: p.warnText,
      bg: p.warnBackground,
    ),
    Importance.info => (
      icon: Icons.info_outline_rounded,
      fg: p.textSecondary,
      bg: p.card,
    ),
  };
}

/// Метка важности: значок и слово на плашке своего цвета.
class ImportanceTag extends StatelessWidget {
  const ImportanceTag({super.key, required this.importance});

  final Importance importance;

  @override
  Widget build(BuildContext context) {
    final s = importanceStyle(context, importance);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: s.bg,
        border: Border.all(color: context.palette.cardBorder),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(s.icon, size: 16, color: s.fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              importanceLabel(importance),
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: s.fg, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

/// Столбцы находки по месяцам: положительные вверх, отрицательные вниз от нулевой линии, у каждого подпись и сумма для чтения с экрана.
/// При крупном шрифте столбцы не помещаются, вместо них таблица.
class ControlBars extends StatelessWidget {
  const ControlBars({super.key, required this.chart});

  final ControlChart chart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final points = chart.points;
    if (isLargeText(context) || points.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final pt in points)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(pt.label, style: theme.textTheme.bodyMedium),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    formatKopecks(pt.valueKopecks),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }
    final maxV = points.fold<int>(
      0,
      (a, e) => e.valueKopecks > a ? e.valueKopecks : a,
    );
    final minV = points.fold<int>(
      0,
      (a, e) => e.valueKopecks < a ? e.valueKopecks : a,
    );
    final span = (maxV - minV) == 0 ? 1 : (maxV - minV);
    const height = 120.0;
    final zeroFromTop = height * maxV / span;
    final accent = context.chartColors.categories.first;
    return Semantics(
      container: true,
      label: context.masked(chart.speech),
      excludeSemantics: true,
      child: Column(
        children: [
          SizedBox(
            height: height,
            child: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: zeroFromTop,
                  child: Container(height: 1, color: p.cardBorder),
                ),
                Row(
                  children: [
                    for (final pt in points)
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned(
                              left: 3,
                              right: 3,
                              top: pt.valueKopecks >= 0
                                  ? zeroFromTop -
                                        height * pt.valueKopecks / span
                                  : zeroFromTop,
                              height: (height * pt.valueKopecks.abs() / span)
                                  .clamp(
                                    pt.valueKopecks == 0 ? 0.0 : 2.0,
                                    height,
                                  ),
                              child: Container(
                                key: Key('control-bar-${pt.label}'),
                                decoration: BoxDecoration(
                                  color: pt.valueKopecks < 0
                                      ? context.chartColors.expense
                                      : accent,
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (final pt in points)
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      shortMonth(pt.label),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: p.textSecondary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Три первые буквы названия месяца из подписи «сентябрь 2026» для подписи под столбцом.
String shortMonth(String label) {
  final word = label.split(' ').first;
  return word.length <= 3 ? word : word.substring(0, 3);
}
