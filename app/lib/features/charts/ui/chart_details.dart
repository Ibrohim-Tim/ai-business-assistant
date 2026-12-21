import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';

import 'package:go_router/go_router.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/skeleton_layouts.dart';
import '../../../app/section_view.dart';
import '../../../app/ui/detail_page.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/compact_money.dart';
import '../../../core/format/money.dart';
import '../../../core/state/section.dart';
import '../bloc/chart_cubit.dart';
import '../data/charts_models.dart';
import 'chart_cards.dart';
import 'chart_colors.dart';
import 'chart_layout.dart' show barScaleOf, lineScaleOf, lineTicks;
import 'chart_painters.dart';
import 'chart_widgets.dart';
import 'charts_messages.dart';

// Экраны-детали вкладки «Графики» (макеты 2–5): «Деньги на счёте», «Расходы по статьям», «Кто должен», «Платежи на 30 дней».
// Данные берутся из тех же Cubit, что и карточки главного экрана (открытие детали запросов не даёт). Под графиком или
// полосой лежит таблица значений: она нужна чтению с экрана и остаётся при крупном шрифте, когда график заменён. Прогнозов,
// оценок и своих формулировок нет: только значения и строки сервера (`summary_text`, `speech_text`).

/// Состояние данных детали (загрузка, ошибка, данные) для Cubit [C]: данные рисует [builder], ошибка с «Повторить» и
/// заглушка загрузки стоят в обычной карточке. После закрытия доступа (подписка, сессия) ничего не рисуется.
class DetailData<C extends ChartCubit<T>, T> extends StatelessWidget {
  const DetailData({
    super.key,
    required this.builder,
    this.skeleton = const DetailSkeleton(),
  });

  final Widget Function(BuildContext context, T data) builder;

  /// Заглушка загрузки по форме содержимого экрана (в карточке под настоящим заголовком экрана).
  final Widget skeleton;

  @override
  Widget build(BuildContext context) => BlocBuilder<C, Section<T>>(
    builder: (context, state) => SectionView<T>(
      section: state,
      onRetry: context.read<C>().load,
      skeleton: skeleton,
      builder: (data) => builder(context, data),
    ),
  );
}

const SizedBox _gap = SizedBox(height: cardGap);

/// Содержимое, которое читается с экрана одной подписью `speech_text` (значения и строка сервера; всё внутри исключено из
/// семантики). Одна такая подпись на деталь; таблица значений лежит отдельно и читается строками.
Widget _spoken(String speech, List<Widget> children) => ChartSemantics(
  speech: speech,
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: children,
  ),
);

// ---- Деньги на счёте (макет 2, без прогноза)

class BalanceDetailScreen extends StatelessWidget {
  const BalanceDetailScreen({super.key});

  @override
  Widget build(BuildContext context) => ChartDetailPage(
    title: balanceCardTitle,
    subtitle: _asOfSubtitle(
      context.watch<ChartCubit<BalanceChart>>().state.data?.asOf,
    ),
    onRefresh: context.read<ChartCubit<BalanceChart>>().refresh,
    children: [
      DetailData<ChartCubit<BalanceChart>, BalanceChart>(
        builder: (_, chart) => _BalanceDetailBody(chart: chart),
      ),
    ],
  );
}

/// Состав денег: расчётный счёт и деньги в пути отдельно, касса отдельной строкой («в остаток не входит»), сумма вместе с кассой. Суммы только
/// из ответа сервера.
class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({required this.breakdown});

  final MoneyBreakdown breakdown;

  @override
  Widget build(BuildContext context) {
    final b = breakdown;
    return DetailCard(
      key: const Key('money-breakdown'),
      title: breakdownCardTitle,
      children: [
        if (b.account != null)
          DetailValueRow(
            key: const Key('breakdown-account'),
            label: breakdownAccountLabel,
            value: formatKopecks(b.account!),
          ),
        if (b.transit != null)
          DetailValueRow(
            key: const Key('breakdown-transit'),
            label: breakdownTransitLabel,
            value: formatKopecks(b.transit!),
            notes: const [breakdownTransitNote],
          ),
        if (b.cash != null)
          DetailValueRow(
            key: const Key('breakdown-cash'),
            label: breakdownCashLabel,
            value: formatKopecks(b.cash!),
            notes: const [breakdownCashNote],
          ),
        if (b.withCash != null)
          DetailValueRow(
            key: const Key('breakdown-with-cash'),
            label: breakdownWithCashLabel,
            value: formatKopecks(b.withCash!),
          ),
      ],
    );
  }
}

String? _asOfSubtitle(CalendarDate? asOf) =>
    asOf == null ? null : chartsAsOfText(asOf);

class _BalanceDetailBody extends StatelessWidget {
  const _BalanceDetailBody({required this.chart});

  final BalanceChart chart;

  @override
  Widget build(BuildContext context) {
    final balance = chart.balanceKopecks;
    if (!chart.hasValues || balance == null) {
      return DetailCard(
        children: [
          ChartSemantics(
            speech: chart.speechText,
            child: ChartCaption(chart.summaryText),
          ),
        ],
      );
    }
    final values = [for (final p in chart.points) p.valueKopecks];
    final labels = [for (final p in chart.points) p.label];
    final partialLast = chart.points.last.partial;
    final unit = lineScaleOf(values).unit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailCard(
          children: [
            _spoken(chart.speechText, [
              ChartBigNumber(formatKopecks(balance)),
              const SizedBox(height: 4),
              ChartCaption(chart.summaryText),
            ]),
          ],
        ),
        if (chart.breakdown case final b?) ...[
          _gap,
          _BreakdownCard(breakdown: b),
        ],
        if (chart.withdrawalsNote case final note?) ...[
          _gap,
          DetailCard(
            key: const Key('withdrawals-note'),
            title: withdrawalsCardTitle,
            children: [ChartCaption(note)],
          ),
        ],
        // график (при крупном шрифте карточка с ним не показывается: значения в таблице ниже)
        ChartOrList(
          points: values.length,
          labelChars: chartLabelChars(labels),
          chart: (_) => Padding(
            padding: const EdgeInsets.only(top: cardGap),
            child: DetailCard(
              key: const Key('detail-chart'),
              title: balanceChartTitle,
              children: [
                AxisCaption(
                  unitLabel: unit.label,
                  truncated: axisIsTruncated(lineTicks(values)),
                ),
                const SizedBox(height: 4),
                ChartPointSelector(
                  resetKey: context.read<ChartCubit<BalanceChart>>().months,
                  texts: [
                    for (final p in chart.points)
                      monthPointText(
                        p.key,
                        balancePointBody(p.valueKopecks),
                        partial: p.partial,
                      ),
                  ],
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
          list: (_) => const SizedBox.shrink(),
        ),
        _gap,
        DetailCard(
          title: valuesByMonthTitle,
          children: [
            for (var i = 0; i < chart.points.length; i++)
              DetailValueRow(
                key: Key('detail-row-$i'),
                label:
                    monthYearText(chart.points[i].key) +
                    (chart.points[i].partial ? partialSuffix : ''),
                value: chart.points[i].valueKopecks == null
                    ? noDataValue
                    : formatKopecks(chart.points[i].valueKopecks!),
              ),
          ],
        ),
      ],
    );
  }
}

// ---- Прибыль (по образцу «Деньги на счёте», без прогноза)

class ProfitDetailScreen extends StatelessWidget {
  const ProfitDetailScreen({super.key});

  @override
  Widget build(BuildContext context) => ChartDetailPage(
    title: profitCardTitle,
    subtitle: _asOfSubtitle(
      context.watch<ChartCubit<CashflowChart>>().state.data?.asOf,
    ),
    onRefresh: context.read<ChartCubit<CashflowChart>>().refresh,
    children: [
      DetailData<ChartCubit<CashflowChart>, CashflowChart>(
        builder: (_, chart) => _ProfitDetailBody(chart: chart),
      ),
    ],
  );
}

class _ProfitDetailBody extends StatelessWidget {
  const _ProfitDetailBody({required this.chart});

  final CashflowChart chart;

  @override
  Widget build(BuildContext context) {
    if (!chart.hasValues) {
      return DetailCard(
        children: [
          ChartSemantics(
            speech: chart.speechText,
            child: ChartCaption(chart.summaryText),
          ),
        ],
      );
    }
    final values = [for (final p in chart.points) p.profitKopecks];
    final labels = [for (final p in chart.points) p.label];
    final last = chart.points.lastWhere((p) => p.hasValues);
    final partialLast = chart.points.last.partial;
    final unit = lineScaleOf(values, zeroBased: true).unit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailCard(
          children: [
            _spoken(chart.speechText, [
              ChartBigNumber(formatKopecks(last.profitKopecks!)),
              const SizedBox(height: 4),
              ChartCaption(chart.summaryText),
            ]),
          ],
        ),
        // линия с нулём на оси (при крупном шрифте карточка с ней не показывается: значения в таблице ниже)
        ChartOrList(
          points: values.length,
          labelChars: chartLabelChars(labels),
          chart: (_) => Padding(
            padding: const EdgeInsets.only(top: cardGap),
            child: DetailCard(
              key: const Key('detail-chart'),
              title: profitChartTitle,
              children: [
                AxisCaption(
                  unitLabel: unit.label,
                  truncated: axisIsTruncated(
                    lineTicks(values, includeZero: true),
                  ),
                ),
                const SizedBox(height: 4),
                ChartPointSelector(
                  resetKey: context.read<ChartCubit<CashflowChart>>().months,
                  texts: [
                    for (final p in chart.points)
                      monthPointText(
                        p.key,
                        profitPointBody(p.profitKopecks),
                        partial: p.partial,
                      ),
                  ],
                  builder: (context, selected, onTap, onDrag) => LineChartView(
                    values: values,
                    labels: labels,
                    partialLast: partialLast,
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
          ),
          list: (_) => const SizedBox.shrink(),
        ),
        _gap,
        DetailCard(
          title: valuesByMonthTitle,
          children: [
            for (var i = 0; i < chart.points.length; i++)
              DetailValueRow(
                key: Key('detail-row-$i'),
                label:
                    monthYearText(chart.points[i].key) +
                    (chart.points[i].partial ? partialSuffix : ''),
                value: chart.points[i].profitKopecks == null
                    ? noDataValue
                    : formatKopecks(chart.points[i].profitKopecks!),
              ),
          ],
        ),
      ],
    );
  }
}

// ---- Расходы по статьям (макет 3)

class ExpensesDetailScreen extends StatefulWidget {
  const ExpensesDetailScreen({super.key});

  @override
  State<ExpensesDetailScreen> createState() => _ExpensesDetailScreenState();
}

class _ExpensesDetailScreenState extends State<ExpensesDetailScreen> {
  /// Показан прошлый месяц целиком (`period=last_month`, отдельный лениво создаваемый Cubit), иначе этот месяц из общего Cubit.
  bool _lastMonth = false;

  @override
  Widget build(BuildContext context) {
    final current = context.watch<ChartCubit<ExpensesChart>>().state.data;
    final period = current?.period;
    final previousKey = period == null ? null : previousMonthKey(period.key);
    return ChartDetailPage(
      title: expensesCardTitle,
      subtitle: _asOfSubtitle(current?.asOf),
      onRefresh: () => _lastMonth
          ? context.read<ExpensesLastMonthCubit>().refresh()
          : context.read<ChartCubit<ExpensesChart>>().refresh(),
      children: [
        if (period != null && previousKey != null) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _MonthChoice(
                key: const Key('month-last'),
                label: context.masked(expensesMonthChoiceLabel(previousKey)),
                selected: _lastMonth,
                onTap: () => setState(() => _lastMonth = true),
              ),
              _MonthChoice(
                key: const Key('month-this'),
                label: context.masked(
                  expensesMonthChoiceLabel(
                    period.key,
                    from: period.from,
                    to: period.to,
                    partial: period.partial,
                  ),
                ),
                selected: !_lastMonth,
                onTap: () => setState(() => _lastMonth = false),
              ),
            ],
          ),
          _gap,
        ],
        if (_lastMonth)
          DetailData<ExpensesLastMonthCubit, ExpensesChart>(
            builder: (_, chart) => _ExpensesDetailBody(chart: chart),
            skeleton: const DetailSkeleton(areaHeight: 300, rows: 20),
          )
        else
          DetailData<ChartCubit<ExpensesChart>, ExpensesChart>(
            builder: (_, chart) => _ExpensesDetailBody(chart: chart),
            skeleton: const DetailSkeleton(areaHeight: 300, rows: 20),
          ),
        _gap,
        const _ExpensesScreenLink(),
      ],
    );
  }
}

/// Строка «Статьи, поставщики и платежи»: ведёт на экран «Расходы» (кольцо долей, статьи, платежи без категории). Экран лежит под этим же
/// корнем (`…/expenses/all`), поэтому «назад» возвращает на подробности диаграммы.
class _ExpensesScreenLink extends StatelessWidget {
  const _ExpensesScreenLink();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    // `go`, а не `push`: «Расходы» лежат дочерним маршрутом этих подробностей, и «назад» возвращает на них по стопке страниц
    void open() => context.go('${GoRouterState.of(context).uri.path}/all');
    return Semantics(
      container: true,
      button: true,
      label: expensesScreenLinkLabel,
      excludeSemantics: true,
      onTap: open,
      child: Container(
        decoration: cardDecoration(context),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('open-expenses-screen'),
          onTap: open,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Icon(Icons.pie_chart_outline_rounded, color: p.accent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: CappedScale(
                      child: Text(
                        expensesScreenLinkLabel,
                        style: theme.textTheme.bodyLarge,
                      ),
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

/// Кнопка выбора месяца: выбранная залита акцентом, область нажатия не меньше 48, одна запись для чтения с экрана.
class _MonthChoice extends StatelessWidget {
  const _MonthChoice({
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
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(64, 48)),
      shape: const WidgetStatePropertyAll(StadiumBorder()),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      ),
    );
    final text = ButtonLabel(label);
    return MergeSemantics(
      child: Semantics(
        selected: selected,
        child: selected
            ? FilledButton(onPressed: onTap, style: style, child: text)
            : OutlinedButton(onPressed: onTap, style: style, child: text),
      ),
    );
  }
}

class _ExpensesDetailBody extends StatelessWidget {
  const _ExpensesDetailBody({required this.chart});

  final ExpensesChart chart;

  @override
  Widget build(BuildContext context) {
    final total = chart.totalKopecks;
    if (!chart.hasValues || total == null) {
      return DetailCard(
        children: [
          ChartSemantics(
            speech: chart.speechText,
            child: ChartCaption(chart.summaryText),
          ),
        ],
      );
    }
    final previous = chart.previous;
    final shown = [
      for (var i = 0; i < chart.items.length; i++)
        if (chart.items[i].amountKopecks > 0)
          BarSegment(
            chart.items[i].amountKopecks,
            context.chartColors.category(i, other: chart.items[i].other),
          ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailCard(
          children: [
            _spoken(chart.speechText, [
              ChartCaption(expensesTotalLabel, secondary: true),
              ChartBigNumber(formatKopecks(total)),
              const SizedBox(height: 4),
              ChartCaption(chart.summaryText),
              const SizedBox(height: 12),
              SegmentedBar(segments: scaleSegments(shown)),
            ]),
          ],
        ),
        if (previous != null) ...[
          _gap,
          DetailCard(
            title: expensesComparisonTitle,
            children: [
              DetailValueRow(
                key: const Key('detail-previous'),
                label:
                    '$expensesPreviousLabel: ${formatDayMonth(previous.period.from)} — ${formatDayMonth(previous.period.to)}',
                value: context.masked(formatKopecks(previous.totalKopecks)),
                notes: [
                  '$expensesChangeLabel: ${formatSignedKopecks(previous.changeKopecks)}'
                      '${previous.changeBps == null ? '' : ' (${formatSignedPercentBps(previous.changeBps!)})'}',
                ],
              ),
            ],
          ),
        ],
        _gap,
        DetailCard(
          title: expensesCategoriesTitle,
          children: [
            for (var i = 0; i < chart.items.length; i++)
              _expenseRow(context, i, chart.items[i]),
          ],
        ),
      ],
    );
  }

  Widget _expenseRow(
    BuildContext context,
    int i,
    ExpenseItem item,
  ) => DetailValueRow(
    key: Key('detail-row-$i'),
    label: context.masked(item.other ? otherCategoriesName : item.category),
    value: context.masked(formatKopecks(item.amountKopecks)),
    color: context.chartColors.category(i, other: item.other),
    bar: item.shareBps / 10000,
    notes: [
      if (item.other) expensesOtherCount(item.count),
      '$expensesShareLabel: ${formatPercentBps(item.shareBps)}',
      '$expensesWasLabel: ${formatKopecks(item.previousAmountKopecks)}',
      '$expensesChangeLabel: ${formatSignedKopecks(item.changeKopecks)}'
          '${item.changeBps == null ? '' : ' (${formatSignedPercentBps(item.changeBps!)})'}',
    ],
  );
}

// ---- Платежи на 30 дней (макет 5)

class PaymentsDetailScreen extends StatelessWidget {
  const PaymentsDetailScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final data = context.watch<ChartCubit<PaymentsChart>>().state.data;
    final from = data?.windowFrom;
    final to = data?.windowTo;
    return ChartDetailPage(
      title: paymentsCardTitle,
      subtitle: from == null || to == null
          ? null
          : paymentsWindowText(from, to),
      onRefresh: context.read<ChartCubit<PaymentsChart>>().refresh,
      children: [
        DetailData<ChartCubit<PaymentsChart>, PaymentsChart>(
          builder: (_, chart) => _PaymentsDetailBody(chart: chart),
          skeleton: const DetailSkeleton(areaHeight: 200, rows: 20),
        ),
      ],
    );
  }
}

class _PaymentsDetailBody extends StatelessWidget {
  const _PaymentsDetailBody({required this.chart});

  final PaymentsChart chart;

  @override
  Widget build(BuildContext context) {
    final total = chart.totalKopecks;
    if (!chart.hasValues || total == null) {
      return DetailCard(
        children: [
          ChartSemantics(
            speech: chart.speechText,
            child: ChartCaption(chart.summaryText),
          ),
        ],
      );
    }
    final unit = barScaleOf([
      for (final w in chart.weeks) <int?>[w.amountKopecks],
    ]).unit;
    final labels = [for (final w in chart.weeks) weekAxisLabel(w.from)];
    final anyUnknown = chart.weeks.any((w) => w.unknownAmountCount > 0);
    final overdue = chart.overdueKopecks;
    final undated = chart.undatedKopecks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailCard(
          children: [
            _spoken(chart.speechText, [
              ChartCaption(paymentsKnownLabel, secondary: true),
              ChartBigNumber(formatKopecks(total)),
              const SizedBox(height: 4),
              ChartCaption(chart.summaryText),
            ]),
          ],
        ),
        ChartOrList(
          points: chart.weeks.length,
          labelChars: chartLabelChars(labels),
          chart: (_) => Padding(
            padding: const EdgeInsets.only(top: cardGap),
            child: DetailCard(
              key: const Key('detail-chart'),
              children: [
                ChartCaption(paymentsUnitText(unit.label), secondary: true),
                const SizedBox(height: 8),
                ChartPointSelector(
                  texts: [
                    for (final w in chart.weeks)
                      weekPointText(
                        w.from,
                        w.to,
                        w.amountKopecks,
                        hasUnknown: w.unknownAmountCount > 0,
                      ),
                  ],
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
          ),
          list: (_) => const SizedBox.shrink(),
        ),
        _gap,
        DetailCard(
          title: paymentsByWeekTitle,
          children: [
            for (var i = 0; i < chart.weeks.length; i++)
              DetailValueRow(
                key: Key('detail-row-$i'),
                label: context.masked(
                  '${formatDayMonth(chart.weeks[i].from)} — ${formatDayMonth(chart.weeks[i].to)}',
                ),
                value: context.masked(
                  formatKopecks(chart.weeks[i].amountKopecks),
                ),
                notes: [
                  if (chart.weeks[i].unknownAmountCount > 0) weekUnknownAmount,
                ],
              ),
          ],
        ),
        if (overdue != null ||
            undated != null ||
            chart.unknownAmountCount > 0) ...[
          _gap,
          DetailCard(
            title: paymentsSeparateTitle,
            children: [
              if (overdue != null)
                DetailValueRow(
                  key: const Key('detail-overdue'),
                  label: paymentsOverdueLabel,
                  value: context.masked(formatKopecks(overdue)),
                  notes: [countText(chart.overdueCount)],
                ),
              if (undated != null)
                DetailValueRow(
                  key: const Key('detail-undated'),
                  label: paymentsUndatedLabel,
                  value: context.masked(formatKopecks(undated)),
                  notes: [countText(chart.undatedCount)],
                ),
              if (chart.unknownAmountCount > 0)
                DetailValueRow(
                  key: const Key('detail-unknown'),
                  label: paymentsUnknownCountLabel,
                  value: context.masked(countText(chart.unknownAmountCount)),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
