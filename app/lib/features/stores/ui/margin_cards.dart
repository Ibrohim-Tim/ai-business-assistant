import 'package:flutter/material.dart' hide Text;

import '../../../app/masked_text.dart';
import '../../../app/theme.dart';
import '../../../app/ui/detail_page.dart' show DetailCard, DetailValueRow;
import '../../../core/format/calendar_date.dart';
import '../../../core/format/money.dart';
import '../../../core/format/plural.dart';
import '../data/stores_models.dart';
import 'store_filter.dart';

// Валовая прибыль (docs/design/profit-margin.md): выручка минус себестоимость проданного, без расходов магазина. Все числа и проценты приходят
// с сервера. Блок показывается только когда сервер прислал `margin`; нет данных о себестоимости — блока нет.

/// «Себестоимость есть за 1 января — 26 июня 2026»; у покрытия из одного дня «Себестоимость есть за 26 июня 2026».
String marginCoverage(MarginView v) {
  final from = v.from;
  final to = v.to;
  if (from == null || to == null) return '';
  if (from == to) return 'Себестоимость есть за ${formatLongDateBreakable(to)}';
  final start = from.year == to.year
      ? formatDayMonth(from)
      : formatLongDateBreakable(from);
  return 'Себестоимость есть за $start — ${formatLongDateBreakable(to)}';
}

/// «Маржа 56,7%, наценка 131,0%»; без базы для процента вместо числа «нет данных».
String marginPercents(MarginView v) {
  final margin = v.marginBps == null
      ? 'нет данных'
      : formatPercentTenthsBps(v.marginBps!);
  final markup = v.markupBps == null
      ? 'нет данных'
      : formatPercentTenthsBps(v.markupBps!);
  return 'Маржа $margin, наценка $markup';
}

String _lines(int n) => '$n ${pluralRu(n, 'строка', 'строки', 'строк')}';

/// Строки-находки: «Себестоимость выше цены: 3 строки, на 12 400 ₽ (входят в прибыль)».
List<String> marginFindingNotes(BuildContext context, MarginView v) {
  return [
    for (final f in v.findings)
      switch (f.kind) {
        MarginFinding.costAbovePrice =>
          'Себестоимость выше цены: ${_lines(f.lines)}, на ${context.maskedRubles(f.amount)} (входят в прибыль)',
        MarginFinding.costProbableError =>
          'Вероятная ошибка себестоимости: ${_lines(f.lines)} (не входят в прибыль)',
        _ => 'Замечание по себестоимости: ${_lines(f.lines)}',
      },
  ];
}

/// Одна строка магазина или итога: прибыль, проценты, продажи без себестоимости и находки.
List<String> marginNotes(
  BuildContext context,
  MarginView v, {
  bool withTest = false,
}) => [
  marginPercents(v),
  if (v.noCostRevenue > 0)
    'Продажи без себестоимости: ${context.maskedRubles(v.noCostRevenue)} (не входят в прибыль)',
  ...marginFindingNotes(context, v),
  if (withTest) testLabel,
];

/// «Магазины»: валовая прибыль по магазинам и итог набора.
class MarginOverviewCard extends StatelessWidget {
  const MarginOverviewCard({super.key, required this.data});

  final StoresOverview data;

  @override
  Widget build(BuildContext context) {
    final total = data.margin;
    if (total == null) return const SizedBox.shrink();
    final muted = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: context.palette.textSecondary);
    final rows = [
      for (final s in data.stores)
        if (s.margin != null) s,
    ];
    return DetailCard(
      title: 'Валовая прибыль',
      children: [
        Text(marginCoverage(total), style: muted),
        const SizedBox(height: 8),
        for (final s in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: DetailValueRow(
              key: Key('margin-${s.info.code}'),
              label: context.masked(s.info.name),
              value: context.maskedRubles(s.margin!.grossProfit),
              notes: marginNotes(
                context,
                s.margin!,
                withTest: !data.salesBased,
              ),
            ),
          ),
        DetailValueRow(
          key: const Key('margin-total'),
          label: data.filtered ? 'Итого по магазину' : 'Итого по компании',
          value: context.maskedRubles(total.grossProfit),
          notes: marginNotes(context, total),
        ),
        const SizedBox(height: 4),
        Text(
          'Валовая прибыль: выручка минус себестоимость проданного, без расходов магазина. Продажи без себестоимости в неё не входят.',
          style: muted,
        ),
      ],
    );
  }
}

/// «Магазин»: валовая прибыль магазина и по месяцам (новые месяцы сверху).
class MarginStoreCard extends StatelessWidget {
  const MarginStoreCard({super.key, required this.data});

  final StoreCard data;

  @override
  Widget build(BuildContext context) {
    final v = data.margin;
    if (v == null) return const SizedBox.shrink();
    final muted = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: context.palette.textSecondary);
    return DetailCard(
      title: 'Валовая прибыль',
      children: [
        Text(marginCoverage(v), style: muted),
        const SizedBox(height: 8),
        DetailValueRow(
          key: const Key('margin-revenue'),
          label: 'Выручка с себестоимостью',
          value: context.maskedRubles(v.revenueCosted),
        ),
        DetailValueRow(
          key: const Key('margin-cost'),
          label: 'Себестоимость',
          value: context.maskedRubles(v.cost),
        ),
        DetailValueRow(
          key: const Key('margin-profit'),
          label: 'Валовая прибыль',
          value: context.maskedRubles(v.grossProfit),
          notes: [marginPercents(v)],
        ),
        if (v.noCostRevenue > 0)
          DetailValueRow(
            key: const Key('margin-no-cost'),
            label: 'Продажи без себестоимости',
            value: context.maskedRubles(v.noCostRevenue),
            notes: const ['Не входят в валовую прибыль'],
          ),
        for (final note in marginFindingNotes(context, v))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(note, style: muted),
          ),
        if (data.marginMonths.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('По месяцам', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          for (final m in data.marginMonths.reversed)
            DetailValueRow(
              key: Key('margin-month-${m.month}'),
              label: _monthTitle(m.month),
              value: context.maskedRubles(m.view.grossProfit),
              notes: marginNotes(context, m.view),
            ),
        ],
        const SizedBox(height: 4),
        Text(data.salesBased ? salesNote : testNote, style: muted),
      ],
    );
  }
}

/// «2026-03» → «Март 2026»; нечитаемое значение показывается как есть.
String _monthTitle(String month) {
  final parts = month.split('-');
  if (parts.length != 2) return month;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  if (y == null || m == null || m < 1 || m > 12) return month;
  final name = monthNominative(m);
  return '${name[0].toUpperCase()}${name.substring(1)} $y';
}
