import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/ui/chunked_column.dart';
import '../../../app/masked_text.dart';

import '../../../app/capped_scale.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/money.dart';
import '../../charts/ui/chart_colors.dart';
import '../../../app/ui/detail_page.dart' show ChartDetailPage, DetailCard;
import '../../charts/ui/charts_messages.dart' show monthYearText;
import '../bloc/category_cubit.dart';
import '../data/expenses_models.dart';
import 'expenses_messages.dart';
import 'expenses_widgets.dart';
import '../../../app/ui/option_switch.dart';
import '../../../app/section_view.dart';

/// Экран статьи: сумма за период и изменение, столбцы по 12 месяцам с выделением выбранных, переключатель «По поставщикам / По платежам»
/// и список с псевдонимами. Примечание про кассовый метод приходит с сервера.
class CategoryScreen extends StatelessWidget {
  const CategoryScreen({super.key, required this.displayName});

  /// Название статьи в заголовке (для платежей без категории это «Без категории»).
  final String displayName;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<CategoryCubit>();
    return BlocBuilder<CategoryCubit, CategoryState>(
      builder: (context, state) => ChartDetailPage(
        longList: true,
        title: displayName,
        subtitle: state.section.data?.periodLabel,
        back: expensesChildBack(expensesBaseOf(context, isRoot: false)),
        onRefresh: cubit.refresh,
        children: [
          SectionView<ExpenseCategoryDetail>(
            section: state.section,
            onRetry: cubit.load,
            builder: (data) => _Body(data: data, by: state.by),
          ),
        ],
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.data, required this.by});

  final ExpenseCategoryDetail data;
  final ExpensesBreakdown by;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final cubit = context.read<CategoryCubit>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailCard(
          key: const Key('category-summary'),
          children: [
            Semantics(
              container: true,
              label: context.masked(data.summaryText),
              child: ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        formatKopecks(data.totalKopecks),
                        key: const Key('category-total'),
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (data.comparison != null &&
                        data.comparison!.phrase.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        data.comparison!.phrase,
                        key: const Key('category-phrase'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: p.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          key: const Key('category-months'),
          title: 'По месяцам',
          children: [MonthBars(months: data.months)],
        ),
        const SizedBox(height: cardGap),
        OptionSwitch<ExpensesBreakdown>(
          label: 'Разбивка списка',
          options: [for (final b in ExpensesBreakdown.values) (b, b.label)],
          selected: by,
          keyOf: (b) => b.key,
          onSelect: cubit.selectBreakdown,
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          key: const Key('category-items'),
          children: [
            if (by == ExpensesBreakdown.suppliers)
              ..._suppliers(context, data)
            else
              ..._payments(context, data),
            if (data.truncated) ...[
              const SizedBox(height: 8),
              Text(
                truncatedNote,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: p.textSecondary,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: cardGap),
        CappedScale(
          child: Text(
            data.note,
            key: const Key('category-note'),
            style: theme.textTheme.bodySmall?.copyWith(color: p.textSecondary),
          ),
        ),
      ],
    );
  }

  List<Widget> _suppliers(BuildContext context, ExpenseCategoryDetail data) {
    if (data.suppliers.isEmpty) return [const Text(suppliersEmpty)];
    final theme = Theme.of(context);
    final p = context.palette;
    return [
      for (final s in data.suppliers)
        _ItemRow(
          title: s.counterparty,
          amount: formatKopecks(s.amountKopecks),
          detail: formatPercentBps(s.shareBps),
          detailColor: p.textSecondary,
          style: theme.textTheme,
        ),
    ];
  }

  List<Widget> _payments(BuildContext context, ExpenseCategoryDetail data) {
    if (data.payments.isEmpty) return [const Text(suppliersEmpty)];
    final theme = Theme.of(context);
    final p = context.palette;
    return [
      ChunkedColumn(
        count: data.payments.length,
        itemBuilder: (_, i) {
          final pay = data.payments[i];
          return _ItemRow(
            title: paymentLine(pay),
            amount: formatKopecks(pay.amountKopecks),
            detail: formatLongDate(pay.date),
            detailColor: p.textSecondary,
            style: theme.textTheme,
          );
        },
      ),
    ];
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({
    required this.title,
    required this.amount,
    required this.detail,
    required this.detailColor,
    required this.style,
  });

  final String title;
  final String amount;
  final String detail;
  final Color detailColor;
  final TextTheme style;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: context.masked('$title, $amount, $detail'),
    excludeSemantics: true,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: SplitRow(
          left: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: style.bodyLarge),
              if (detail.isNotEmpty)
                Text(
                  detail,
                  style: style.bodySmall?.copyWith(color: detailColor),
                ),
            ],
          ),
          right: Text(
            amount,
            style: style.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ),
    ),
  );
}

/// Столбцы по месяцам: выбранные окном цветом статьи, остальные приглушены; у каждого подпись месяца и сумма для чтения с экрана.
/// При крупном шрифте столбцы не помещаются: вместо них таблица «месяц и сумма».
class MonthBars extends StatelessWidget {
  const MonthBars({super.key, required this.months});

  final List<CategoryMonth> months;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final peak = months.fold<int>(
      0,
      (a, m) => m.amountKopecks > a ? m.amountKopecks : a,
    );
    if (isLargeText(context)) {
      return Column(
        children: [
          for (final m in months)
            _ItemRow(
              title: monthYearText(m.key) + (m.partial ? ' (неполный)' : ''),
              amount: formatKopecks(m.amountKopecks),
              detail: m.selected ? 'выбранный период' : '',
              detailColor: p.textSecondary,
              style: theme.textTheme,
            ),
        ],
      );
    }
    final accent = context.chartColors.categories.first;
    return SizedBox(
      height: 140,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final m in months)
            Expanded(
              child: Semantics(
                container: true,
                label: context.masked(
                  '${monthYearText(m.key)}${m.partial ? ' (неполный)' : ''}: ${formatKopecks(m.amountKopecks)}${m.selected ? ', выбранный период' : ''}',
                ),
                excludeSemantics: true,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Flexible(
                      child: FractionallySizedBox(
                        heightFactor: peak == 0
                            ? 0.02
                            : (m.amountKopecks / peak).clamp(0.02, 1.0),
                        child: Container(
                          key: Key('bar-${m.key}'),
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: m.selected
                                ? accent
                                : context.chartColors.outline,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(3),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        m.label,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: p.textSecondary,
                          fontWeight: m.selected
                              ? FontWeight.w700
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
