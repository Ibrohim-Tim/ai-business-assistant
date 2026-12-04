import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/money.dart';
import '../../../core/state/section.dart';
import '../../charts/ui/chart_colors.dart';
import '../../charts/ui/chart_details.dart'
    show ChartDetailPage, DetailBack, DetailCard;
import '../../expenses/ui/expenses_widgets.dart' show sectionBody;
import '../bloc/debts_cubit.dart';
import '../data/debts_models.dart';
import 'debts_messages.dart';
import 'debts_sheets.dart';

/// Карточка контрагента: сумма, просрочка, срок оплаты (общий или свой), динамика по месяцам, документы от старых к новым.
class DebtCardScreen extends StatelessWidget {
  const DebtCardScreen({super.key, required this.root, required this.name});

  final String root;
  final String name;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DebtCardCubit>();
    return BlocBuilder<DebtCardCubit, Section<DebtCard>>(
      builder: (context, section) => ChartDetailPage(
        title: name,
        back: DetailBack(
          label: debtsTitle,
          semanticLabel: 'Назад к долгам',
          fallbackPath: root,
        ),
        onRefresh: cubit.refresh,
        children: [
          sectionBody<DebtCard>(
            section,
            onRetry: cubit.load,
            builder: (card) => _Content(card: card),
          ),
        ],
      ),
    );
  }
}

class _Content extends StatefulWidget {
  const _Content({required this.card});

  final DebtCard card;

  @override
  State<_Content> createState() => _ContentState();
}

class _ContentState extends State<_Content> {
  bool _failed = false;

  Future<void> _changeTerm(DebtCard card) async {
    final cubit = context.read<DebtCardCubit>();
    final picked = await showTermSheet(
      context,
      current: card.termSource == TermSource.counterparty
          ? card.termDays
          : null,
      title: cardTermSheetTitle,
      resetLabel: cardTermReset,
    );
    if (picked == null) return;
    final result = await cubit.setTerm(picked == -1 ? null : picked);
    if (mounted) setState(() => _failed = result == TermResult.failed);
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailCard(
          key: const Key('card-summary'),
          children: [
            Semantics(
              container: true,
              label: context.masked(
                '${formatKopecks(card.amountKopecks)}, ${card.daysOverdue > 0 ? overdueChip(card.daysOverdue) : cardNotOverdue}',
              ),
              excludeSemantics: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    formatKopecks(card.amountKopecks),
                    key: const Key('card-amount'),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    card.daysOverdue > 0
                        ? overdueChip(card.daysOverdue)
                        : cardNotOverdue,
                    key: const Key('card-overdue'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          key: const Key('card-term'),
          title: cardTermTitle,
          children: [
            Text(
              termLine(card),
              key: const Key('card-term-line'),
              style: theme.textTheme.bodyLarge,
            ),
            if (card.termSource != TermSource.contract) ...[
              const SizedBox(height: 8),
              Semantics(
                button: true,
                label: cardTermChange,
                excludeSemantics: true,
                onTap: () => _changeTerm(card),
                child: OutlinedButton(
                  key: const Key('card-term-change'),
                  onPressed: () => _changeTerm(card),
                  child: const Text(cardTermChange),
                ),
              ),
            ],
            if (_failed) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(
                  cardSaveFailed,
                  key: const Key('card-term-failed'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: context.palette.error,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          key: const Key('card-history'),
          title: cardHistoryTitle,
          children: [_History(history: card.history)],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          key: const Key('card-documents'),
          title: cardDocumentsTitle,
          children: [
            for (var i = 0; i < card.documents.length; i++) ...[
              if (i > 0) const Divider(height: 16),
              _DocumentRow(doc: card.documents[i]),
            ],
            const SizedBox(height: 10),
            Text(
              cardFifoNote,
              key: const Key('card-fifo'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DocumentRow extends StatelessWidget {
  const _DocumentRow({required this.doc});

  final DebtDocument doc;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: context.masked(documentSpeech(doc)),
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  doc.documentDate == null
                      ? 'Без даты документа'
                      : formatLongDate(doc.documentDate!),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (doc.dueDate != null)
                  Text(
                    'Срок ${formatLongDate(doc.dueDate!)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                Text(
                  doc.daysOverdue > 0
                      ? overdueChip(doc.daysOverdue)
                      : cardNotOverdue,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formatKopecks(doc.amountKopecks),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// Динамика по месяцам: столбцы последних 12 месяцев (месяцы без остатка — нулевые) и при крупном шрифте таблица вместо столбцов.
class _History extends StatelessWidget {
  const _History({required this.history});

  final List<DebtMonth> history;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (history.isEmpty) {
      return Text(
        cardNoHistory,
        key: const Key('card-history-empty'),
        style: theme.textTheme.bodyMedium,
      );
    }
    final last = history.last.month;
    final byKey = {
      for (final h in history) h.month.year * 12 + h.month.month: h,
    };
    final months = <(CalendarDate, int)>[];
    for (var i = 11; i >= 0; i--) {
      final index = last.year * 12 + last.month - i;
      final year = (index - 1) ~/ 12;
      final month = (index - 1) % 12 + 1;
      final key = year * 12 + month;
      if (key < history.first.month.year * 12 + history.first.month.month) {
        continue;
      }
      months.add((
        CalendarDate(year, month, 1),
        byKey[key]?.amountKopecks ?? 0,
      ));
    }
    final maxAmount = months.fold<int>(1, (m, e) => e.$2 > m ? e.$2 : m);
    final speech = [
      for (final (d, a) in months)
        '${monthShort(d)} ${d.year}: ${formatKopecks(a)}',
    ].join('; ');
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    if (large) {
      return Column(
        key: const Key('card-history-table'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (d, a) in months)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(child: Text('${monthShort(d)} ${d.year}')),
                  Text(
                    formatKopecks(a),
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
    final color = context.chartColors.line;
    return Semantics(
      container: true,
      label: context.masked('$cardHistoryTitle. $speech'),
      excludeSemantics: true,
      child: SizedBox(
        key: const Key('card-history-bars'),
        height: 96,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final (d, a) in months)
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      height: a == 0 ? 2 : 4 + 68 * a / maxAmount,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      monthShort(d),
                      maxLines: 1,
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
