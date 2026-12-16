import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/ui/chunked_column.dart';
import '../../../app/masked_text.dart';

import 'package:go_router/go_router.dart';

import '../../../app/capped_scale.dart';
import '../../../app/router.dart' show controlFindingUri, controlQualityPath;
import '../../../app/theme.dart';
import '../../../app/ui/detail_page.dart'
    show ChartDetailPage, DetailCard, moreBack;
import '../bloc/control_cubit.dart';
import '../data/control_models.dart';
import 'control_messages.dart';
import 'control_widgets.dart';
import '../../../app/section_view.dart';

/// «Контроль учёта»: счётчики «Важно · Внимание · К сведению», находки по важности, скрытые и проверенные, «Качество данных». Находки
/// считает сервер по таблицам клиента; ничего из них не советует, только факты и вопрос бухгалтеру.
class ControlScreen extends StatelessWidget {
  const ControlScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ControlListCubit>();
    return BlocBuilder<ControlListCubit, ControlListState>(
      builder: (context, state) => ChartDetailPage(
        longList: true,
        title: controlTitle,
        subtitle: state.section.data?.asOf == null ? null : null,
        back: moreBack,
        onRefresh: cubit.refresh,
        children: [
          SectionView<ControlList>(
            section: state.section,
            onRetry: cubit.load,
            builder: (data) =>
                _Body(data: data, showResolved: state.showResolved),
          ),
        ],
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.data, required this.showResolved});

  final ControlList data;
  final bool showResolved;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ControlListCubit>();
    final theme = Theme.of(context);
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (data.asOf == null)
          const DetailCard(
            children: [Text(noDataYetText, key: Key('control-nodata'))],
          )
        else ...[
          _Counters(data: data),
          const SizedBox(height: cardGap),
          if (data.findings.isEmpty)
            DetailCard(
              key: const Key('control-clear'),
              children: [
                Row(
                  children: [
                    Icon(Icons.check_circle_outline_rounded, color: p.calmText),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        allClearText,
                        style: theme.textTheme.bodyLarge,
                      ),
                    ),
                  ],
                ),
              ],
            )
          else
            ChunkedColumn(
              count: data.findings.length,
              itemBuilder: (_, i) {
                final f = data.findings[i];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _FindingTile(
                    finding: f,
                    onTap: () => context.push(controlFindingUri(f.key)),
                  ),
                );
              },
            ),
          if (data.resolvedCount > 0) ...[
            const SizedBox(height: 4),
            _Row(
              key: const Key('control-resolved-toggle'),
              icon: showResolved ? Icons.expand_less : Icons.expand_more,
              label: context.masked(
                resolvedToggle(data.resolvedCount, showResolved),
              ),
              onTap: cubit.toggleResolved,
            ),
            if (showResolved)
              for (final f in data.resolved) ...[
                const SizedBox(height: 8),
                _ResolvedTile(finding: f),
              ],
          ],
          const SizedBox(height: cardGap),
          _Row(
            key: const Key('control-quality'),
            icon: Icons.fact_check_outlined,
            label: qualityRowLabel,
            onTap: () => context.push(controlQualityPath),
          ),
        ],
      ],
    );
  }
}

class _Counters extends StatelessWidget {
  const _Counters({required this.data});

  final ControlList data;

  @override
  Widget build(BuildContext context) {
    final items = [
      (Importance.important, data.important),
      (Importance.attention, data.attention),
      (Importance.info, data.info),
    ];
    final speech = [for (final (i, n) in items) '${importanceLabel(i)}: $n']
        .join(', ');
    return Semantics(
      container: true,
      label: context.masked(speech),
      excludeSemantics: true,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (i, n) in items) _Counter(importance: i, count: n),
        ],
      ),
    );
  }
}

class _Counter extends StatelessWidget {
  const _Counter({required this.importance, required this.count});

  final Importance importance;
  final int count;

  @override
  Widget build(BuildContext context) {
    final s = importanceStyle(context, importance);
    final theme = Theme.of(context);
    return Container(
      key: Key('counter-${importance.name}'),
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: s.bg,
        border: Border.all(color: context.palette.cardBorder),
        borderRadius: BorderRadius.circular(cardRadius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(s.icon, size: 18, color: s.fg),
          const SizedBox(width: 6),
          Text(
            '$count',
            style: theme.textTheme.titleMedium?.copyWith(
              color: s.fg,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              importanceLabel(importance),
              style: theme.textTheme.bodyMedium?.copyWith(color: s.fg),
            ),
          ),
        ],
      ),
    );
  }
}

class _FindingTile extends StatelessWidget {
  const _FindingTile({required this.finding, required this.onTap});

  final ControlFinding finding;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return Semantics(
      container: true,
      button: true,
      label: context.masked(
        '${importanceLabel(finding.importance)}. ${finding.title}. ${finding.headline}',
      ),
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: p.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(cardRadius),
          side: BorderSide(color: p.cardBorder),
        ),
        child: InkWell(
          key: Key('finding-${finding.key}'),
          borderRadius: BorderRadius.circular(cardRadius),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ImportanceTag(importance: finding.importance),
                        const SizedBox(height: 8),
                        Text(
                          finding.title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          finding.headline,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: p.textSecondary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Скрытая или проверенная находка: заголовок, слово статуса и «Вернуть в список».
class _ResolvedTile extends StatelessWidget {
  const _ResolvedTile({required this.finding});

  final ControlFinding finding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return Container(
      key: Key('resolved-${finding.key}'),
      padding: const EdgeInsets.all(14),
      decoration: cardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            statusLabel(finding.status),
            style: theme.textTheme.labelMedium?.copyWith(
              color: p.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(finding.title, style: theme.textTheme.titleSmall),
          Text(
            finding.headline,
            style: theme.textTheme.bodyMedium?.copyWith(color: p.textSecondary),
          ),
          const SizedBox(height: 6),
          OutlinedButton(
            key: Key('restore-${finding.key}'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () async {
              final summary = context.read<ControlSummaryCubit>();
              final r = await context.read<ControlListCubit>().setStatus(
                finding.key,
                FindingStatus.open,
              );
              if (r == StatusResult.saved) unawaited(summary.refresh());
              if (r == StatusResult.failed && context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text(statusFailedText)));
              }
            },
            child: const Text(restoreAction),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return Semantics(
      container: true,
      button: true,
      label: context.masked(label),
      excludeSemantics: true,
      onTap: onTap,
      child: Container(
        decoration: cardDecoration(context),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  Icon(icon, color: p.accent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: CappedScale(
                      child: Text(label, style: theme.textTheme.bodyLarge),
                    ),
                  ),
                  Icon(Icons.chevron_right, color: p.textSecondary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
