import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';

import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/money.dart';
import '../../../core/state/section.dart';
import '../../charts/ui/chart_details.dart' show ChartDetailPage, DetailCard;
import '../../expenses/ui/expenses_widgets.dart' show sectionBody;
import '../bloc/control_cubit.dart';
import '../data/control_models.dart';
import 'control_messages.dart';
import 'finding_screen.dart' show controlBack;

/// «Качество данных»: когда обновлено, источник, период, полосы покрытия (число и доля, подпись обязательна), проверки (только те, что
/// передал загрузчик) и «Вручную проверено N из M».
class QualityScreen extends StatelessWidget {
  const QualityScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<QualityCubit>();
    return BlocBuilder<QualityCubit, Section<ControlQuality>>(
      builder: (context, state) => ChartDetailPage(
        title: qualityTitle,
        back: controlBack,
        onRefresh: cubit.refresh,
        children: [
          sectionBody<ControlQuality>(
            state,
            onRetry: cubit.load,
            builder: (q) => _Body(q: q),
          ),
        ],
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.q});

  final ControlQuality q;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    Widget line(String label, String value, {Key? key}) => Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Semantics(
        container: true,
        label: context.masked('$label: $value'),
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: p.textSecondary,
              ),
            ),
            Text(
              value,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
    final period = dataPeriod(q.from, q.to);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailCard(
          key: const Key('quality-about'),
          children: [
            if (q.updatedAt != null)
              line(qualityUpdatedLabel, formatLongDate(q.updatedAt!)),
            if (q.source.isNotEmpty) line(qualitySourceLabel, q.source),
            if (period.isNotEmpty) line(qualityPeriodLabel, period),
            line(
              'Находки',
              manualProgress(q.manualChecked, q.manualTotal),
              key: const Key('quality-manual'),
            ),
          ],
        ),
        if (q.coverage.isNotEmpty) ...[
          const SizedBox(height: cardGap),
          DetailCard(
            key: const Key('quality-coverage'),
            title: coverageTitle,
            children: [for (final c in q.coverage) _CoverageBar(item: c)],
          ),
        ],
        const SizedBox(height: cardGap),
        DetailCard(
          key: const Key('quality-checks'),
          title: checksTitle,
          children: [
            if (q.checks.isEmpty) const Text(noChecksText),
            for (final c in q.checks)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Semantics(
                  container: true,
                  label: context.masked(
                    '${c.label}: ${c.notRun
                        ? 'сверка не проводилась'
                        : c.ok
                        ? 'без расхождений'
                        : 'есть расхождения'}. ${c.detail}',
                  ),
                  excludeSemantics: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        c.notRun
                            ? Icons.info_outline_rounded
                            : c.ok
                            ? Icons.check_circle_outline_rounded
                            : Icons.error_outline_rounded,
                        size: 20,
                        color: c.notRun
                            ? p.textSecondary
                            : c.ok
                            ? p.calmText
                            : p.alertText,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(c.label, style: theme.textTheme.bodyLarge),
                            Text(
                              c.detail,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: p.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Полоса покрытия: подпись, «N из M · P%» и заливка по доле; смысл несёт текст, не цвет.
class _CoverageBar extends StatelessWidget {
  const _CoverageBar({required this.item});

  final CoverageItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final share = formatPercentBps(item.shareBps);
    final fraction = (item.shareBps / 10000).clamp(0.0, 1.0);
    return Padding(
      key: Key('coverage-${item.id}'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Semantics(
        container: true,
        label: context.masked(
          '${item.label}: ${item.count} из ${item.total}, $share',
        ),
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(item.label, style: theme.textTheme.bodyLarge),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Stack(
                children: [
                  Container(height: 8, color: p.cardBorder),
                  FractionallySizedBox(
                    widthFactor: fraction,
                    child: Container(height: 8, color: p.accentFill),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${item.count} из ${item.total} · $share',
              style: theme.textTheme.bodySmall?.copyWith(
                color: p.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
