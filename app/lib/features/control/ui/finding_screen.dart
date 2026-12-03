import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';

import 'package:go_router/go_router.dart';

import '../../../app/router.dart' show controlPath;
import '../../../app/theme.dart';
import '../../../core/state/section.dart';
import '../../charts/ui/chart_details.dart'
    show ChartDetailPage, DetailBack, DetailCard;
import '../../expenses/ui/expenses_widgets.dart' show sectionBody;
import '../bloc/control_cubit.dart';
import '../data/control_models.dart';
import 'control_messages.dart';
import 'control_widgets.dart';

const DetailBack controlBack = DetailBack(
  label: controlBackLabel,
  semanticLabel: controlBackSemantics,
  fallbackPath: controlPath,
);

/// Находка: важность, заголовок и главное число, график и ключевые числа, фиксированный «Вопрос бухгалтеру» (выделяется и копируется),
/// кнопки «Отметить проверенным» и «Скрыть». Статус хранится на сервере у клиента.
class FindingScreen extends StatefulWidget {
  const FindingScreen({super.key});

  @override
  State<FindingScreen> createState() => _FindingScreenState();
}

class _FindingScreenState extends State<FindingScreen> {
  bool _saving = false;

  Future<void> _set(FindingStatus status) async {
    if (_saving) return;
    setState(() => _saving = true);
    final result = await context.read<FindingCubit>().setStatus(status);
    if (!mounted) return;
    setState(() => _saving = false);
    switch (result) {
      case StatusResult.saved:
        unawaited(context.read<ControlSummaryCubit>().refresh());
        if (status != FindingStatus.open && context.canPop()) context.pop();
      case StatusResult.failed:
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text(statusFailedText)));
      case StatusResult.closed:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<FindingCubit>();
    return BlocBuilder<FindingCubit, Section<ControlFinding>>(
      builder: (context, state) => ChartDetailPage(
        title: state.data?.title ?? controlTitle,
        back: controlBack,
        onRefresh: cubit.refresh,
        children: [
          sectionBody<ControlFinding>(
            state,
            onRetry: cubit.load,
            builder: (f) => _Body(finding: f, saving: _saving, onSet: _set),
          ),
        ],
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required this.finding,
    required this.saving,
    required this.onSet,
  });

  final ControlFinding finding;
  final bool saving;
  final Future<void> Function(FindingStatus) onSet;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: ImportanceTag(importance: finding.importance),
        ),
        const SizedBox(height: 8),
        Text(
          finding.headline,
          key: const Key('finding-headline'),
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: cardGap),
        if (finding.chart != null) ...[
          DetailCard(
            key: const Key('finding-chart'),
            title: finding.chart!.title,
            children: [ControlBars(chart: finding.chart!)],
          ),
          const SizedBox(height: cardGap),
        ],
        if (finding.facts.isNotEmpty) ...[
          DetailCard(
            key: const Key('finding-facts'),
            title: factsTitle,
            children: [
              for (final f in finding.facts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Semantics(
                    container: true,
                    label: context.masked('${f.label}: ${f.value}'),
                    excludeSemantics: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          f.label,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: p.textSecondary,
                          ),
                        ),
                        Text(
                          f.value,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: cardGap),
        ],
        DetailCard(
          key: const Key('finding-question'),
          title: questionTitle,
          children: [
            SelectableText(
              context.masked(finding.question),
              style: theme.textTheme.bodyLarge,
            ),
          ],
        ),
        const SizedBox(height: cardGap),
        if (finding.status == FindingStatus.open) ...[
          FilledButton(
            key: const Key('mark-checked'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: saving ? null : () => onSet(FindingStatus.checked),
            child: Text(saving ? 'Сохраняю…' : markCheckedAction),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('hide'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: saving ? null : () => onSet(FindingStatus.hidden),
            child: const Text(hideAction),
          ),
        ] else ...[
          Text(
            statusLabel(finding.status),
            key: const Key('finding-status'),
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('restore'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: saving ? null : () => onSet(FindingStatus.open),
            child: const Text(restoreAction),
          ),
        ],
      ],
    );
  }
}
