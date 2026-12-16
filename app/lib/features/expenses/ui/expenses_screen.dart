import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/ui/chunked_column.dart';
import '../../../app/masked_text.dart';

import 'package:go_router/go_router.dart';

import '../../../app/capped_scale.dart';
import '../../../app/router.dart' show expenseCategoryUri, expenseReviewUri;
import '../../../app/theme.dart';
import '../../../core/format/money.dart';
import '../../charts/ui/chart_colors.dart';
import '../../../app/ui/detail_page.dart' show ChartDetailPage, DetailCard;
import '../bloc/expenses_cubit.dart';
import '../../stores/bloc/stores_cubits.dart';
import '../../stores/ui/store_filter.dart' show StoreFilterBar;
import '../data/expenses_models.dart';
import 'expenses_messages.dart';
import 'expenses_widgets.dart';
import '../../../app/ui/option_switch.dart';
import '../../../app/section_view.dart';

/// Экран «Расходы»: переключатель Месяц / Год / Всё, кольцо долей с суммой и сравнением, плашка «без категории» и список статей.
/// Числа, доли и фразы приходят готовыми с сервера. Открывается из «Ещё».
class ExpensesScreen extends StatelessWidget {
  const ExpensesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<ExpensesCubit>();
    final base = expensesBaseOf(context, isRoot: true);
    final storeFilter = StoreFilterBar.available(context);
    Widget screen = BlocBuilder<ExpensesCubit, ExpensesState>(
      builder: (context, state) => ChartDetailPage(
        title: expensesTitle,
        subtitle: state.section.data?.periodLabel,
        back: expensesRootBack(base),
        onRefresh: cubit.refresh,
        children: [
          // общий фильтр магазина: у клиента с разбивкой «Расходы» сужаются до выбранного магазина (суммы по долям)
          if (storeFilter) const StoreFilterBar(),
          OptionSwitch<ExpensesRange>(
            label: rangeGroupLabel,
            options: [for (final r in ExpensesRange.values) (r, r.label)],
            selected: state.range,
            keyOf: (r) => r.key,
            onSelect: cubit.selectRange,
          ),
          const SizedBox(height: cardGap),
          SectionView<ExpensesOverview>(
            section: state.section,
            onRetry: cubit.load,
            builder: (data) =>
                _OverviewBody(data: data, range: state.range, base: base),
          ),
        ],
      ),
    );
    if (storeFilter) {
      screen = BlocListener<StoreFilterCubit, Set<String>>(
        listener: (_, _) => cubit.refresh(),
        child: screen,
      );
    }
    return screen;
  }
}

class _OverviewBody extends StatelessWidget {
  const _OverviewBody({
    required this.data,
    required this.range,
    required this.base,
  });

  final ExpensesOverview data;
  final ExpensesRange range;

  /// Путь экрана «Расходы»: статья и «Требует проверки» лежат под ним.
  final String base;

  @override
  Widget build(BuildContext context) {
    final total = data.totalKopecks;
    if (total == null) {
      return DetailCard(
        children: [Text(data.summaryText, key: const Key('expenses-nodata'))],
      );
    }
    if (!data.hasSpending) {
      return DetailCard(
        children: [Text(noSpendingText, key: const Key('expenses-empty'))],
      );
    }
    final theme = Theme.of(context);
    final p = context.palette;
    final large = isLargeText(context);
    final size = large ? 200.0 : 220.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailCard(
          key: const Key('expenses-summary'),
          children: [
            Semantics(
              container: true,
              label: context.masked(data.speechText),
              child: ExcludeSemantics(
                child: Column(
                  children: [
                    Center(
                      child: ExpensesDonut(
                        categories: data.categories,
                        other: data.other,
                        size: size,
                        centerKey: total,
                        center: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            formatKopecks(total),
                            key: const Key('expenses-total'),
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (data.periodLine.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      CappedScale(
                        child: Text(
                          data.periodLine,
                          key: const Key('expenses-period'),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: p.textSecondary,
                          ),
                        ),
                      ),
                    ],
                    if (data.comparison != null &&
                        data.comparison!.phrase.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      CappedScale(
                        child: Text(
                          data.comparison!.phrase,
                          key: const Key('expenses-phrase'),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: p.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
        if (data.uncategorized != null) ...[
          const SizedBox(height: cardGap),
          _Plaque(share: data.uncategorized!, base: base),
        ],
        const SizedBox(height: cardGap),
        DetailCard(
          key: const Key('expenses-list'),
          children: [
            ChunkedColumn(
              count: data.categories.length,
              itemBuilder: (_, i) {
                final c = data.categories[i];
                return _CategoryTile(row: c, onTap: () => _open(context, c));
              },
            ),
            if (data.other != null) _OtherTile(other: data.other!),
          ],
        ),
      ],
    );
  }

  void _open(BuildContext context, ExpenseCategoryRow row) {
    if (row.needsReview) {
      context.push(expenseReviewUri(base));
      return;
    }
    final period = range == ExpensesRange.all ? null : data.periodKey;
    context.push(expenseCategoryUri(base, row.name, range.key, period));
  }
}

/// Жёлтая плашка «N% расходов без категории · Проверить»: ведёт на «Требует проверки». Смысл несут слова и значок, не цвет.
class _Plaque extends StatelessWidget {
  const _Plaque({required this.share, required this.base});

  final ExpenseUncategorized share;
  final String base;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      button: true,
      label: context.masked(uncategorizedSpeech(share.shareBps)),
      excludeSemantics: true,
      onTap: () => context.push(expenseReviewUri(base)),
      child: Material(
        color: p.warnBackground,
        borderRadius: BorderRadius.circular(cardRadius),
        child: InkWell(
          key: const Key('expenses-plaque'),
          borderRadius: BorderRadius.circular(cardRadius),
          onTap: () => context.push(expenseReviewUri(base)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: p.warnText,
                    size: scaledIconSize(context, 22),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: CappedScale(
                      child: Text(
                        '${uncategorizedPlaque(share.shareBps)} · $reviewAction',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: p.warnText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  Icon(Icons.chevron_right, color: p.warnText),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.row, required this.onTap});

  final ExpenseCategoryRow row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final change = changeText(row);
    final (icon, color) = switch (row.direction) {
      ChangeDirection.up => (Icons.arrow_upward, p.alertText),
      ChangeDirection.down => (Icons.arrow_downward, p.calmText),
      ChangeDirection.fresh => (Icons.add, p.textSecondary),
      ChangeDirection.flat => (Icons.remove, p.textSecondary),
      ChangeDirection.none => (null, p.textSecondary),
    };
    final name = categoryDisplayName(row);
    final amount = formatKopecks(row.amountKopecks);
    final share = formatPercentBps(row.shareBps);
    final speech = [
      name,
      amount,
      share,
      if (change.isNotEmpty) change,
    ].join(', ');
    return Semantics(
      container: true,
      button: true,
      label: context.masked(speech),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: Key('category-${row.name}'),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: SplitRow(
              rightStart: 24,
              left: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    margin: const EdgeInsets.only(right: 12),
                    decoration: BoxDecoration(
                      color: categoryColor(context, row.colorRank),
                      shape: BoxShape.circle,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name, style: theme.textTheme.bodyLarge),
                        if (change.isNotEmpty)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (icon != null)
                                Icon(
                                  icon,
                                  size: scaledIconSize(context, 16),
                                  color: color,
                                ),
                              if (icon != null) const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  change,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: color,
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              right: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            amount,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          share,
                          style: theme.textTheme.bodySmall?.copyWith(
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

/// «Остальное (N)»: мелкие статьи одной строкой, без перехода (у свёрнутого набора нет своего экрана).
class _OtherTile extends StatelessWidget {
  const _OtherTile({required this.other});

  final ExpenseOther other;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final amount = formatKopecks(other.amountKopecks);
    final share = formatPercentBps(other.shareBps);
    return Semantics(
      container: true,
      label: context.masked('${otherLabel(other.count)}, $amount, $share'),
      excludeSemantics: true,
      child: ConstrainedBox(
        key: const Key('category-other'),
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: SplitRow(
            rightStart: 24,
            left: Row(
              children: [
                Container(
                  width: 12,
                  height: 12,
                  margin: const EdgeInsets.only(right: 12),
                  decoration: BoxDecoration(
                    color: context.chartColors.otherCategory,
                    shape: BoxShape.circle,
                  ),
                ),
                Expanded(
                  child: Text(
                    otherLabel(other.count),
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
              ],
            ),
            right: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          amount,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        share,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: p.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
