import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';

import '../../../app/capped_scale.dart';
import '../../../app/skeleton_layouts.dart';
import '../../../app/section_problem.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/compact_money.dart';
import '../../../core/format/money.dart';
import '../../../core/state/section.dart';
import '../bloc/chart_cubit.dart';
import '../data/charts_models.dart';
import 'chart_colors.dart';
import 'chart_layout.dart' show barScaleOf, lineScaleOf, lineTicks;
import '../../stores/ui/store_filter.dart' show CompanyOnlyNote;
import 'chart_painters.dart';
import 'chart_widgets.dart';
import 'charts_messages.dart';

/// Карточка раздела: своя загрузка, своя ошибка и свои данные ([ChartCubit] именно этой карточки). Ошибка показывается
/// внутри карточки с «Повторить», остальные карточки от неё не зависят. После закрытия доступа (подписка, сессия) карточка
/// ничего не рисует: экран уже уходит.
class ChartSectionCard<T> extends StatelessWidget {
  const ChartSectionCard({
    super.key,
    required this.title,
    required this.builder,
    this.skeleton = const ChartCardSkeleton(),
    this.onOpen,
    this.openKey,
    this.companyOnly = false,
  });

  final String title;
  final Widget Function(BuildContext context, T data) builder;

  /// Карточка не делится по магазинам (остаток, долги, платежи): пока выбран магазин, под заголовком подпись «по всей компании».
  final bool companyOnly;

  /// Заглушка загрузки по форме содержимого карточки (под настоящим заголовком).
  final Widget skeleton;

  /// Переход в деталь (у карточек без детали `null`).
  final VoidCallback? onOpen;
  final Key? openKey;

  @override
  Widget build(BuildContext context) => BlocBuilder<ChartCubit<T>, Section<T>>(
    builder: (context, state) {
      final onRetry = context.read<ChartCubit<T>>().load;
      final data = state.data;
      if (data != null) {
        return ChartCardFrame(
          title: title,
          onOpen: onOpen,
          openKey: openKey,
          children: [
            if (companyOnly) const CompanyOnlyNote(),
            builder(context, data),
            if (state.failure != null)
              SectionProblem(
                failure: state.failure!,
                stale: true,
                onRetry: onRetry,
              ),
          ],
        );
      }
      if (state.failure != null) {
        return ChartCardFrame(
          title: title,
          children: [
            SectionProblem(
              failure: state.failure!,
              stale: false,
              onRetry: onRetry,
            ),
          ],
        );
      }
      if (state.loading) {
        return ChartCardFrame(title: title, children: [skeleton]);
      }
      return const SizedBox.shrink();
    },
  );
}

TextStyle _big(BuildContext context) =>
    Theme.of(context).textTheme.headlineLarge!
        .copyWith(fontSize: 28, height: 36 / 28);

/// Крупное число карточки: не переносится, а уменьшается по ширине; масштаб заголовка ограничен.
class ChartBigNumber extends StatelessWidget {
  const ChartBigNumber(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => CappedScale(
    child: Align(
      alignment: Alignment.centerLeft,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(text, style: _big(context)),
      ),
    ),
  );
}

class ChartCaption extends StatelessWidget {
  const ChartCaption(this.text, {super.key, this.secondary = false});

  final String text;
  final bool secondary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: secondary ? theme.subtitle : theme.textTheme.bodyMedium,
    );
  }
}

/// Только текст сервера (нет данных, пусто): без графика.
class _TextOnly extends StatelessWidget {
  const _TextOnly({required this.summary, required this.speech});

  final String summary;
  final String speech;

  @override
  Widget build(BuildContext context) =>
      ChartSemantics(speech: speech, child: ChartCaption(summary));
}

int chartLabelChars(Iterable<String> labels) =>
    labels.fold<int>(1, (m, l) => l.length > m ? l.length : m);

// ---- Деньги на счёте

class BalanceCardBody extends StatelessWidget {
  const BalanceCardBody({super.key, required this.chart});

  final BalanceChart chart;

  @override
  Widget build(BuildContext context) {
    final balance = chart.balanceKopecks;
    if (!chart.hasValues || balance == null) {
      return _TextOnly(summary: chart.summaryText, speech: chart.speechText);
    }
    final values = [for (final p in chart.points) p.valueKopecks];
    final labels = [for (final p in chart.points) p.label];
    final partialLast = chart.points.last.partial;
    final unit = lineScaleOf(values).unit;
    final truncated = axisIsTruncated(lineTicks(values));
    final pointTexts = [
      for (final p in chart.points)
        monthPointText(
          p.key,
          balancePointBody(p.valueKopecks),
          partial: p.partial,
        ),
    ];
    // вся карточка читается одной подписью: с пометкой «Шкала не с нуля», только когда график с осью на экране (не список)
    Widget content(Widget middle) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ChartBigNumber(formatKopecks(balance)),
        const SizedBox(height: 12),
        middle,
        const SizedBox(height: 12),
        ChartCaption(chart.summaryText),
      ],
    );
    return ChartOrList(
      points: values.length,
      labelChars: chartLabelChars(labels),
      chart: (_) => ChartSemantics(
        speech: chart.speechText,
        note: truncated ? axisNotZeroNote : null,
        child: content(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AxisCaption(unitLabel: unit.label, truncated: truncated),
              const SizedBox(height: 4),
              ChartPointSelector(
                texts: pointTexts,
                resetKey: context.read<ChartCubit<BalanceChart>>().months,
                builder: (context, selected, onTap, onDrag) => LineChartView(
                  values: values,
                  labels: labels,
                  partialLast: partialLast,
                  selectedIndex: selected,
                  onTapIndex: onTap,
                  onDragIndex: onDrag,
                ),
              ),
              if (partialLast) ...[
                const SizedBox(height: 4),
                const ChartCaption(partialMonthNote, secondary: true),
              ],
            ],
          ),
        ),
      ),
      list: (_) => ChartSemantics(
        speech: chart.speechText,
        child: content(
          ValueRows(
            rows: [
              for (final p in chart.points)
                ValueRow(
                  monthYearText(p.key) + (p.partial ? partialSuffix : ''),
                  [
                    p.valueKopecks == null
                        ? noDataValue
                        : formatKopecks(p.valueKopecks!),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---- Доходы и расходы по месяцам

class IncomeExpensesCardBody extends StatelessWidget {
  const IncomeExpensesCardBody({super.key, required this.chart});

  final CashflowChart chart;

  @override
  Widget build(BuildContext context) {
    if (!chart.hasValues) {
      return _TextOnly(summary: chart.summaryText, speech: chart.speechText);
    }
    final groupValues = [
      for (final p in chart.points) <int?>[p.incomeKopecks, p.expenseKopecks],
    ];
    final unit = barScaleOf(groupValues).unit;
    final pointTexts = [
      for (final p in chart.points)
        monthPointText(
          p.key,
          incomeExpensePointBody(p.incomeKopecks, p.expenseKopecks),
          partial: p.partial,
        ),
    ];
    final labels = [for (final p in chart.points) p.label];
    final partialLast = chart.points.last.partial;
    return ChartSemantics(
      speech: chart.speechText,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ChartOrList(
            points: chart.points.length,
            labelChars: chartLabelChars(labels),
            chart: (_) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ChartCaption(
                  unitRangeText(unit.label, labels.first, labels.last),
                  secondary: true,
                ),
                const SizedBox(height: 8),
                const _Legend(),
                const SizedBox(height: 8),
                ChartPointSelector(
                  texts: pointTexts,
                  resetKey: context.read<ChartCubit<CashflowChart>>().months,
                  builder: (context, selected, onTap, onDrag) => BarChartView(
                    groups: [
                      for (final p in chart.points)
                        BarGroup(
                          label: context.masked(p.label),
                          values: [p.incomeKopecks, p.expenseKopecks],
                          partial: p.partial,
                        ),
                    ],
                    colors: [
                      context.chartColors.income,
                      context.chartColors.expense,
                    ],
                    selectedIndex: selected,
                    onTapIndex: onTap,
                    onDragIndex: onDrag,
                  ),
                ),
                if (partialLast) ...[
                  const SizedBox(height: 4),
                  const ChartCaption(partialMonthNote, secondary: true),
                ],
              ],
            ),
            list: (_) => ValueRows(rows: _cashflowRows(chart)),
          ),
          const SizedBox(height: 12),
          ChartCaption(chart.summaryText),
        ],
      ),
    );
  }
}

List<ValueRow> _cashflowRows(CashflowChart chart) => [
  for (final p in chart.points)
    ValueRow(
      monthYearText(p.key) + (p.partial ? partialSuffix : ''),
      p.hasValues
          ? <String>[
              '$incomeLegend: ${formatKopecks(p.incomeKopecks!)}',
              '$expenseLegend: ${formatKopecks(p.expenseKopecks!)}',
              '$profitCardTitle: ${formatKopecks(p.profitKopecks!)}',
            ]
          : <String>[noDataValue],
    ),
];

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 16,
    runSpacing: 4,
    children: [
      for (final (color, text) in [
        (context.chartColors.income, incomeLegend),
        (context.chartColors.expense, expenseLegend),
      ])
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 6),
            Text(text, style: Theme.of(context).textTheme.bodyMedium),
          ],
        ),
    ],
  );
}

// ---- Прибыль

class ProfitCardBody extends StatelessWidget {
  const ProfitCardBody({super.key, required this.chart});

  final CashflowChart chart;

  @override
  Widget build(BuildContext context) {
    if (!chart.hasValues) {
      return _TextOnly(summary: chart.summaryText, speech: chart.speechText);
    }
    final values = [for (final p in chart.points) p.profitKopecks];
    final labels = [for (final p in chart.points) p.label];
    final last = chart.points.lastWhere((p) => p.hasValues);
    final unit = lineScaleOf(values, zeroBased: true).unit;
    final pointTexts = [
      for (final p in chart.points)
        monthPointText(
          p.key,
          profitPointBody(p.profitKopecks),
          partial: p.partial,
        ),
    ];
    final partialLast = chart.points.last.partial;
    return ChartSemantics(
      speech: chart.speechText,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ChartBigNumber(formatKopecks(last.profitKopecks!)),
          const SizedBox(height: 8),
          ChartOrList(
            points: values.length,
            labelChars: chartLabelChars(labels),
            chart: (_) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AxisCaption(
                  unitLabel: unit.label,
                  truncated: axisIsTruncated(
                    lineTicks(values, includeZero: true),
                  ),
                ),
                const SizedBox(height: 4),
                ChartPointSelector(
                  texts: pointTexts,
                  resetKey: context.read<ChartCubit<CashflowChart>>().months,
                  builder: (context, selected, onTap, onDrag) => LineChartView(
                    values: values,
                    labels: labels,
                    partialLast: partialLast,
                    showEndValues: true,
                    zeroBased: true,
                    selectedIndex: selected,
                    onTapIndex: onTap,
                    onDragIndex: onDrag,
                  ),
                ),
                if (partialLast) ...[
                  const SizedBox(height: 4),
                  const ChartCaption(partialMonthNote, secondary: true),
                ],
              ],
            ),
            list: (_) => ValueRows(rows: _cashflowRows(chart)),
          ),
          const SizedBox(height: 12),
          ChartCaption(chart.summaryText),
        ],
      ),
    );
  }
}

// ---- Расходы по статьям

/// Статьи для легенды: первые [limit], остальные собраны в одну строку «Остальные статьи» (вместе со свёрткой сервера).
List<({String name, int amount, Color color})> expenseLegendRows(
  ExpensesChart chart, {
  required ChartPalette palette,
  int limit = 4,
}) {
  final rows = <({String name, int amount, Color color})>[];
  var restAmount = 0;
  var hasRest = false;
  for (var i = 0; i < chart.items.length; i++) {
    final item = chart.items[i];
    if (item.amountKopecks <= 0) continue;
    if (i < limit && !item.other) {
      rows.add((
        name: item.category,
        amount: item.amountKopecks,
        color: palette.category(i, other: false),
      ));
    } else {
      hasRest = true;
      restAmount += item.amountKopecks;
    }
  }
  if (hasRest) {
    rows.add((
      name: otherCategoriesName,
      amount: restAmount,
      color: palette.otherCategory,
    ));
  }
  return rows;
}

class ExpensesCardBody extends StatelessWidget {
  const ExpensesCardBody({super.key, required this.chart});

  final ExpensesChart chart;

  @override
  Widget build(BuildContext context) {
    if (!chart.hasValues) {
      return _TextOnly(summary: chart.summaryText, speech: chart.speechText);
    }
    final shown = [
      for (var i = 0; i < chart.items.length; i++)
        if (chart.items[i].amountKopecks > 0)
          BarSegment(
            chart.items[i].amountKopecks,
            context.chartColors.category(i, other: chart.items[i].other),
          ),
    ];
    return ChartSemantics(
      speech: chart.speechText,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ChartCaption(chart.summaryText),
          const SizedBox(height: 12),
          SegmentedBar(segments: scaleSegments(shown)),
          const SizedBox(height: 6),
          for (final row in expenseLegendRows(
            chart,
            palette: context.chartColors,
          ))
            LegendRow(
              color: row.color,
              label: context.masked(row.name),
              value: context.masked(formatKopecks(row.amount)),
            ),
        ],
      ),
    );
  }
}

/// Доли сегментов целыми числами: сумма копеек не влезает в `flex` как есть, берётся пропорция на 1000.
List<BarSegment> scaleSegments(List<BarSegment> segments) {
  final total = segments.fold<int>(0, (s, e) => s + e.flex);
  if (total <= 0) return segments;
  return [
    for (final s in segments)
      BarSegment((s.flex * 1000 / total).round().clamp(1, 1000), s.color),
  ];
}

// ---- Кто должен

class AgingCardBody extends StatelessWidget {
  const AgingCardBody({super.key, required this.chart});

  final AgingChart chart;

  @override
  Widget build(BuildContext context) {
    if (!chart.hasValues) {
      return _TextOnly(summary: chart.summaryText, speech: chart.speechText);
    }
    final buckets = [
      for (final b in chart.buckets)
        if (b.amountKopecks > 0) b,
    ];
    Color colorOf(String key) =>
        context.chartColors.aging[key] ?? context.chartColors.otherCategory;
    return ChartSemantics(
      speech: chart.speechText,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ChartCaption(chart.summaryText),
          const SizedBox(height: 12),
          SegmentedBar(
            segments: scaleSegments([
              for (final b in buckets)
                BarSegment(b.amountKopecks, colorOf(b.key)),
            ]),
          ),
          const SizedBox(height: 6),
          for (final b in buckets)
            LegendRow(
              color: colorOf(b.key),
              label: context.masked(agingBucketLabel(b.key)),
              value: context.masked(formatKopecks(b.amountKopecks)),
            ),
        ],
      ),
    );
  }
}

// ---- Платежи на 30 дней

class PaymentsCardBody extends StatelessWidget {
  const PaymentsCardBody({super.key, required this.chart});

  final PaymentsChart chart;

  @override
  Widget build(BuildContext context) {
    if (!chart.hasValues) {
      return _TextOnly(summary: chart.summaryText, speech: chart.speechText);
    }
    final unit = barScaleOf([
      for (final w in chart.weeks) <int?>[w.amountKopecks],
    ]).unit;
    final pointTexts = [
      for (final w in chart.weeks)
        weekPointText(
          w.from,
          w.to,
          w.amountKopecks,
          hasUnknown: w.unknownAmountCount > 0,
        ),
    ];
    final labels = [for (final w in chart.weeks) weekAxisLabel(w.from)];
    final anyUnknown = chart.weeks.any((w) => w.unknownAmountCount > 0);
    return ChartSemantics(
      speech: chart.speechText,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ChartCaption(chart.summaryText),
          const SizedBox(height: 12),
          ChartOrList(
            points: chart.weeks.length,
            labelChars: chartLabelChars(labels),
            chart: (_) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ChartCaption(paymentsUnitText(unit.label), secondary: true),
                const SizedBox(height: 8),
                ChartPointSelector(
                  texts: pointTexts,
                  builder: (context, selected, onTap, onDrag) => BarChartView(
                    groups: [
                      for (var i = 0; i < chart.weeks.length; i++)
                        BarGroup(
                          label: context.masked(labels[i]),
                          values: [chart.weeks[i].amountKopecks],
                          unknownAbove: chart.weeks[i].unknownAmountCount > 0,
                        ),
                    ],
                    colors: [context.chartColors.payment],
                    showValues: true,
                    selectedIndex: selected,
                    onTapIndex: onTap,
                    onDragIndex: onDrag,
                  ),
                ),
                if (anyUnknown) ...[
                  const SizedBox(height: 4),
                  const ChartCaption(unknownAmountNote, secondary: true),
                ],
              ],
            ),
            list: (_) => ValueRows(
              rows: [
                for (final w in chart.weeks)
                  ValueRow(
                    '${formatDayMonth(w.from)} — ${formatDayMonth(w.to)}',
                    [
                      formatKopecks(w.amountKopecks),
                      if (w.unknownAmountCount > 0) weekUnknownAmount,
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
