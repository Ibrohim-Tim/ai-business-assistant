import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../app/capped_scale.dart';
import '../../../app/masked_text.dart';
import '../../../app/money_loader.dart';
import '../../../app/router.dart' show debtCardUri, settingsPath;
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/money.dart';
import '../../../core/storage/settings_store.dart';
import '../../charts/ui/chart_colors.dart';
import '../../charts/ui/chart_details.dart'
    show ChartDetailPage, DetailBack, DetailCard;
import '../../expenses/ui/expenses_widgets.dart' show sectionBody;
import '../../settings/bloc/settings_cubit.dart';
import '../bloc/debts_cubit.dart';
import '../data/debts_api.dart';
import '../data/debts_models.dart';
import 'debts_messages.dart';
import 'debts_sheets.dart';

/// Кнопка «назад» экрана «Долги» по корню: из «Ещё», из «Графиков» или из «Обзора».
DetailBack debtsRootBack(String root) {
  if (root.startsWith('/charts/')) {
    return const DetailBack(
      label: debtsBackCharts,
      semanticLabel: debtsBackChartsSemantics,
      fallbackPath: '/charts',
    );
  }
  if (root.startsWith('/home/')) {
    return const DetailBack(
      label: debtsBackOverview,
      semanticLabel: debtsBackOverviewSemantics,
      fallbackPath: '/home',
    );
  }
  return const DetailBack(
    label: debtsBackMore,
    semanticLabel: debtsBackMoreSemantics,
    fallbackPath: '/more',
  );
}

/// Запрос списка из запомненных настроек экрана (сортировка, фильтр, два переключателя).
DebtQuery debtQueryFromSettings(
  SettingsCubit settings,
  DebtSide side, {
  DebtFilter? filter,
}) {
  final s = settings.state;
  return DebtQuery(
    side: side,
    sort: debtSortOf(s.listSort),
    filter: filter ?? debtFilterOf(s.debtsFilter),
    hideSmall: s.debtsHideSmall,
    hideAdvances: s.debtsHideAdvances,
  );
}

/// «Долги»: сумма, возрастные корзины, список контрагентов; срок оплаты по умолчанию меняется в настройках, срок контрагента на его
/// карточке. Возраст, просрочку и суммы считает сервер.
class DebtsScreen extends StatelessWidget {
  const DebtsScreen({super.key, required this.root});

  /// Корень маршрута (`/more/debts`, `/charts/debts`, `/home/debts`): от него зависят «назад» и адрес карточки.
  final String root;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DebtsCubit>();
    final settings = context.watch<SettingsCubit>();
    return BlocListener<SettingsCubit, AppSettings>(
      listenWhen: (a, b) =>
          a.listSort != b.listSort ||
          a.debtsFilter != b.debtsFilter ||
          a.debtsHideSmall != b.debtsHideSmall ||
          a.debtsHideAdvances != b.debtsHideAdvances,
      listener: (context, _) {
        final q = cubit.state.query;
        final next = debtQueryFromSettings(
          settings,
          q.side,
        ).copyWith(text: q.text);
        if (next.sort != q.sort ||
            next.filter != q.filter ||
            next.hideSmall != q.hideSmall ||
            next.hideAdvances != q.hideAdvances) {
          unawaited(cubit.setQuery(next));
        }
      },
      child: BlocBuilder<DebtsCubit, DebtsState>(
        builder: (context, state) => ChartDetailPage(
          title: debtsTitle,
          back: debtsRootBack(root),
          onRefresh: cubit.refresh,
          children: [
            _SideSwitch(
              side: state.query.side,
              onChanged: (side) =>
                  cubit.setQuery(state.query.copyWith(side: side)),
            ),
            const SizedBox(height: cardGap),
            sectionBody<DebtsOverview>(
              state.section,
              onRetry: cubit.load,
              builder: (data) => _Body(root: root, data: data, state: state),
            ),
          ],
        ),
      ),
    );
  }
}

class _SideSwitch extends StatelessWidget {
  const _SideSwitch({required this.side, required this.onChanged});

  final DebtSide side;
  final ValueChanged<DebtSide> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      key: const Key('debts-side-switch'),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(controlRadius),
        border: Border.all(color: p.cardBorder),
      ),
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          for (final s in DebtSide.values)
            Expanded(
              child: _SideButton(
                key: Key('side-${s.code}'),
                label: sideLabel(s),
                selected: s == side,
                onTap: () => s == side ? null : onChanged(s),
              ),
            ),
        ],
      ),
    );
  }
}

class _SideButton extends StatelessWidget {
  const _SideButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        borderRadius: BorderRadius.circular(controlRadius - 4),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? p.accentFill : null,
            borderRadius: BorderRadius.circular(controlRadius - 4),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall?.copyWith(
              color: selected ? p.onAccent : theme.colorScheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.root, required this.data, required this.state});

  final String root;
  final DebtsOverview data;
  final DebtsState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cubit = context.read<DebtsCubit>();
    if (data.asOf == null) {
      return const DetailCard(
        children: [Text(debtsNoDataYet, key: Key('debts-nodata'))],
      );
    }
    final filtersActive =
        state.query.text.trim().isNotEmpty ||
        state.query.filter != DebtFilter.all ||
        state.query.hideSmall ||
        (state.query.side == DebtSide.suppliers && state.query.hideAdvances);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Summary(data: data),
        if (!data.isEmpty) ...[
          const SizedBox(height: cardGap),
          _AgingCard(data: data),
        ],
        if (data.assumedCount > 0) ...[
          const SizedBox(height: cardGap),
          _AssumedNote(termDays: data.assumedTermDays),
        ],
        if (data.advancesCount > 0) ...[
          const SizedBox(height: cardGap),
          DetailCard(
            key: const Key('debts-advances'),
            children: [
              Text(
                advancesLine(data.advancesKopecks, data.advancesCount),
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
        ],
        const SizedBox(height: cardGap),
        _SearchAndFilters(
          query: state.query,
          hasAdvances: data.advancesCount > 0,
        ),
        const SizedBox(height: cardGap),
        if (data.isEmpty && !filtersActive)
          const DetailCard(
            children: [Text(debtsEmpty, key: Key('debts-empty'))],
          )
        else if (data.items.isEmpty)
          DetailCard(
            key: const Key('debts-nothing'),
            children: [
              Text(debtsNothingFound, style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(debtsNothingFoundHint, style: theme.textTheme.bodyMedium),
            ],
          )
        else
          for (final item in data.items) ...[
            _DebtRow(
              item: item,
              onTap: () async {
                await context.push(
                  debtCardUri(root, data.side.code, item.counterparty),
                );
                if (context.mounted) unawaited(cubit.refresh());
              },
            ),
            const SizedBox(height: 8),
          ],
        if (data.moreCount > 0)
          _MoreButton(
            count: data.moreCount,
            loading: state.loadingMore,
            failed: state.moreFailed,
            onTap: cubit.showMore,
          ),
      ],
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.data});

  final DebtsOverview data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final asOf = data.asOf;
    return DetailCard(
      key: const Key('debts-summary'),
      children: [
        Semantics(
          container: true,
          label: context.masked(
            '${sideLabel(data.side)}: ${formatKopecks(data.totalKopecks)}. ${summaryLine(data)}',
          ),
          excludeSemantics: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                formatKopecks(data.totalKopecks),
                key: const Key('debts-total'),
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                summaryLine(data),
                key: const Key('debts-summary-line'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (asOf != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Данные на ${formatLongDate(asOf)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

Color _bucketColor(BuildContext context, int index, String key) {
  final c = context.chartColors;
  if (key == 'no_date') return c.otherCategory;
  return c.categories[index % c.categories.length];
}

class _AgingCard extends StatelessWidget {
  const _AgingCard({required this.data});

  final DebtsOverview data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = [
      for (final b in data.buckets)
        if (b.amountKopecks > 0) b,
    ];
    final speech = [
      for (final b in data.buckets)
        '${bucketLabel(b.key)}: ${formatKopecks(b.amountKopecks)}',
    ].join('; ');
    return DetailCard(
      key: const Key('debts-aging'),
      title: debtsAgingTitle,
      children: [
        Semantics(
          container: true,
          label: context.masked('$debtsAgingTitle. $speech'),
          excludeSemantics: true,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 16,
              child: Row(
                // без растяжения цветные участки без содержимого получали высоту 0 и полоса возраста не рисовалась
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < data.buckets.length; i++)
                    if (data.buckets[i].amountKopecks > 0)
                      Expanded(
                        flex: data.buckets[i].shareBps.clamp(1, 10000),
                        child: ColoredBox(
                          color: _bucketColor(context, i, data.buckets[i].key),
                        ),
                      ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        for (final b in shown)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Semantics(
              container: true,
              label: context.masked(
                '${bucketLabel(b.key)}, ${formatKopecks(b.amountKopecks)}, ${counterpartiesCount(b.count)}',
              ),
              excludeSemantics: true,
              child: Row(
                key: Key('bucket-${b.key}'),
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: _bucketColor(
                        context,
                        data.buckets.indexOf(b),
                        b.key,
                      ),
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: context.palette.cardBorder),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      bucketLabel(b.key),
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    formatKopecks(b.amountKopecks),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

String counterpartiesCount(int n) => 'счетов: $n';

class _AssumedNote extends StatelessWidget {
  const _AssumedNote({required this.termDays});

  final int termDays;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final label = '${assumedNote(termDays)} $debtsAssumedChange';
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: () => context.push(settingsPath),
      child: InkWell(
        key: const Key('debts-assumed'),
        borderRadius: BorderRadius.circular(cardRadius),
        onTap: () => context.push(settingsPath),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.all(12),
          decoration: cardDecoration(context),
          child: Text.rich(
            TextSpan(
              style: theme.textTheme.bodyMedium,
              children: [
                TextSpan(text: '${assumedNote(termDays)} '),
                TextSpan(
                  text: '$debtsAssumedChange ›',
                  style: TextStyle(
                    color: p.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchAndFilters extends StatefulWidget {
  const _SearchAndFilters({required this.query, required this.hasAdvances});

  final DebtQuery query;

  /// В данных стороны есть переплаты: только тогда в листе фильтров есть переключатель «Не показывать авансы».
  final bool hasAdvances;

  @override
  State<_SearchAndFilters> createState() => _SearchAndFiltersState();
}

class _SearchAndFiltersState extends State<_SearchAndFilters> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.query.text,
  );
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _apply(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      final cubit = context.read<DebtsCubit>();
      unawaited(cubit.setQuery(cubit.state.query.copyWith(text: text)));
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            color: p.card,
            borderRadius: BorderRadius.circular(controlRadius),
          ),
          child: Semantics(
            label: debtsSearchLabel,
            child: TextField(
              key: const Key('debts-search'),
              controller: _controller,
              onChanged: (v) {
                setState(() {});
                _apply(v);
              },
              textInputAction: TextInputAction.search,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                hint: ExcludeSemantics(
                  child: Text(
                    debtsSearchHint,
                    style: theme.textTheme.bodyLarge?.copyWith(color: p.hint),
                  ),
                ),
                filled: false,
                prefixIcon: ExcludeSemantics(
                  child: Icon(Icons.search_rounded, color: p.hint),
                ),
                suffixIcon: _controller.text.isEmpty
                    ? null
                    : IconButton(
                        key: const Key('debts-search-clear'),
                        tooltip: debtsSearchClear,
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: () {
                          _controller.clear();
                          setState(() {});
                          _apply('');
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Semantics(
            button: true,
            label: debtsFiltersButton,
            excludeSemantics: true,
            onTap: () => showDebtsFiltersSheet(
              context,
              side: widget.query.side,
              hasAdvances: widget.hasAdvances,
            ),
            child: InkWell(
              key: const Key('debts-filters'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => showDebtsFiltersSheet(
                context,
                side: widget.query.side,
                hasAdvances: widget.hasAdvances,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.tune_rounded, color: p.accent),
                    const SizedBox(width: 8),
                    Flexible(
                      child: CappedScale(
                        child: Text(
                          debtsFiltersButton,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: p.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DebtRow extends StatelessWidget {
  const _DebtRow({required this.item, required this.onTap});

  final DebtItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.5;
    return Semantics(
      button: true,
      label: context.masked(itemSpeech(item)),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: Key('debt-${item.counterparty}'),
        borderRadius: BorderRadius.circular(cardRadius),
        onTap: onTap,
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.all(12),
          decoration: cardDecoration(context),
          child: Flex(
            // при крупном шрифте сумма уходит под имя: в одной строке им не хватает ширины
            direction: stacked ? Axis.vertical : Axis.horizontal,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _MaybeExpanded(
                expanded: !stacked,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.counterparty,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (item.overdue || item.oldestAgeDays != null) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 2,
                        children: [
                          if (item.overdue)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.schedule_rounded,
                                  size: scaledIconSize(context, 16),
                                  color: p.error,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    overdueChip(item.daysOverdue),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          if (item.oldestAgeDays != null)
                            Text(
                              oldestLine(item.oldestAgeDays!),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: stacked ? 0 : 8, height: stacked ? 6 : 0),
              Text(
                formatKopecks(item.amountKopecks),
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MoreButton extends StatelessWidget {
  const _MoreButton({
    required this.count,
    required this.loading,
    required this.failed,
    required this.onTap,
  });

  final int count;
  final bool loading;
  final bool failed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final label = failed ? debtsMoreRetry : moreText(count);
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: loading ? null : onTap,
      child: InkWell(
        key: const Key('debts-more'),
        borderRadius: BorderRadius.circular(cardRadius),
        onTap: loading ? null : onTap,
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 52),
          alignment: Alignment.center,
          padding: const EdgeInsets.all(12),
          decoration: cardDecoration(context),
          child: loading
              ? MoneyLoader.inButton()
              : Text(
                  label,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: p.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
      ),
    );
  }
}

/// В строке (горизонтально) занимает остаток ширины, в столбце (вертикально) растягивать нечего.
class _MaybeExpanded extends StatelessWidget {
  const _MaybeExpanded({required this.expanded, required this.child});

  final bool expanded;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      expanded ? Expanded(child: child) : child;
}
