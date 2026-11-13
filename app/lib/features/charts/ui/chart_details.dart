import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/router.dart' show chartsPathRoot;
import '../../../app/section_problem.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/compact_money.dart';
import '../../../core/format/money.dart';
import '../../../core/state/section.dart';
import '../bloc/chart_cubit.dart';
import '../data/charts_models.dart';
import 'chart_cards.dart';
import 'chart_colors.dart';
import 'chart_layout.dart' show lineTicks;
import 'chart_painters.dart';
import 'chart_widgets.dart';
import 'charts_messages.dart';

// Экраны-детали вкладки «Графики» (макеты 2–5): «Деньги на счёте», «Расходы по статьям», «Кто должен», «Платежи на 30 дней».
// Данные берутся из тех же Cubit, что и карточки главного экрана (открытие детали запросов не даёт). Под графиком или
// полосой лежит таблица значений: она нужна чтению с экрана и остаётся при крупном шрифте, когда график заменён. Прогнозов,
// оценок и своих формулировок нет: только значения и строки сервера (`summary_text`, `speech_text`).

/// Назад из детали: на вкладку «Графики». Если деталь открыта без вкладки под ней (ссылка), переход на саму вкладку.
void closeChartDetail(BuildContext context) {
  if (context.canPop()) {
    context.pop();
  } else {
    context.go(chartsPathRoot);
  }
}

/// Каркас детали: кнопка «назад», заголовок, подзаголовок, содержимое; тянуть вниз — обновить [onRefresh]. Панели вкладок
/// на детали нет (её прячет оболочка).
class ChartDetailPage extends StatelessWidget {
  const ChartDetailPage({
    super.key,
    required this.title,
    required this.children,
    required this.onRefresh,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: onRefresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              screenPadding,
              8,
              screenPadding,
              24,
            ),
            children: [
              const Align(
                alignment: Alignment.centerLeft,
                child: _BackButton(),
              ),
              const SizedBox(height: 4),
              CappedScale(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      container: true,
                      header: true,
                      child: Text(
                        title,
                        key: const Key('detail-title'),
                        style: theme.textTheme.headlineLarge,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        subtitle!,
                        key: const Key('detail-subtitle'),
                        style: theme.subtitle,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: cardGap),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

/// «‹ Графики»: область нажатия не меньше 48 в обе стороны, для чтения с экрана — «Назад к графикам».
class _BackButton extends StatelessWidget {
  const _BackButton();

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: backToChartsLabel,
    excludeSemantics: true,
    onTap: () => closeChartDetail(context),
    child: InkWell(
      key: const Key('detail-back'),
      onTap: () => closeChartDetail(context),
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.chevron_left_rounded,
              size: 28,
              color: AppColors.accent,
            ),
            CappedScale(
              child: Text(
                chartsTitle,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: AppColors.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    ),
  );
}

/// Карточка детали: белая, с рамкой; [title] — необязательный заголовок раздела.
class DetailCard extends StatelessWidget {
  const DetailCard({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: cardDecoration(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) ...[
          Semantics(
            container: true,
            header: true,
            child: Text(
              title!,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 8),
        ],
        ...children,
      ],
    ),
  );
}

/// Строка таблицы значений: подпись слева, сумма справа (на крупном шрифте под подписью); читается с экрана одной записью.
/// Суммы не переносятся, а уменьшаются по ширине; подписи переносятся по словам.
class DetailValueRow extends StatelessWidget {
  const DetailValueRow({
    super.key,
    required this.label,
    required this.value,
    this.notes = const [],
    this.color,
    this.bar,
  });

  final String label;
  final String value;

  /// Дополнительные строки значений под основной (прошлый период, изменение, примечание).
  final List<String> notes;

  /// Цветной квадрат слева (соответствие полосе).
  final Color? color;

  /// Доля 0…1 для тонкой полосы под строкой (только для глаза, из семантики исключена).
  final double? bar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, constraints) => Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 2,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (color != null) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(3),
                              border: Border.all(color: ChartColors.outline),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Text(label, style: theme.textTheme.titleSmall),
                      ),
                    ],
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        value,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (bar != null) ...[
              const SizedBox(height: 6),
              ExcludeSemantics(
                child: _ShareBar(share: bar!, color: color),
              ),
            ],
            for (final note in notes)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(note, style: theme.subtitle),
              ),
          ],
        ),
      ),
    );
  }
}

/// Тонкая полоса доли: фон светлый, заливка цветом статьи.
class _ShareBar extends StatelessWidget {
  const _ShareBar({required this.share, this.color});

  final double share;
  final Color? color;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(4),
    child: SizedBox(
      height: 8,
      child: Stack(
        children: [
          Container(color: ChartColors.grid),
          FractionallySizedBox(
            widthFactor: share.clamp(0.0, 1.0),
            child: Container(color: color ?? ChartColors.line),
          ),
        ],
      ),
    ),
  );
}

/// Состояние данных детали (загрузка, ошибка, данные) для Cubit [C]: данные рисует [builder], ошибка с «Повторить» и
/// заглушка загрузки стоят в обычной карточке. После закрытия доступа (подписка, сессия) ничего не рисуется.
class DetailData<C extends ChartCubit<T>, T> extends StatelessWidget {
  const DetailData({
    super.key,
    required this.builder,
    this.skeletonHeight = 200,
  });

  final Widget Function(BuildContext context, T data) builder;
  final double skeletonHeight;

  @override
  Widget build(BuildContext context) => BlocBuilder<C, Section<T>>(
    builder: (context, state) {
      final onRetry = context.read<C>().load;
      final data = state.data;
      if (data != null) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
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
        return DetailCard(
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
        return DetailCard(
          children: [
            Semantics(
              label: loadingLabel,
              child: Container(
                height: skeletonHeight,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        );
      }
      return const SizedBox.shrink();
    },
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
    final unit = axisUnitFor([for (final v in values) ?v]);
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
                LineChartView(
                  values: values,
                  labels: labels,
                  partialLast: partialLast,
                  unit: unit,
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
                label: expensesMonthChoiceLabel(previousKey),
                selected: _lastMonth,
                onTap: () => setState(() => _lastMonth = true),
              ),
              _MonthChoice(
                key: const Key('month-this'),
                label: expensesMonthChoiceLabel(
                  period.key,
                  from: period.from,
                  to: period.to,
                  partial: period.partial,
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
          )
        else
          DetailData<ChartCubit<ExpensesChart>, ExpensesChart>(
            builder: (_, chart) => _ExpensesDetailBody(chart: chart),
          ),
      ],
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
            ChartColors.category(i, other: chart.items[i].other),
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
                value: formatKopecks(previous.totalKopecks),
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
              _expenseRow(i, chart.items[i]),
          ],
        ),
      ],
    );
  }

  Widget _expenseRow(int i, ExpenseItem item) => DetailValueRow(
    key: Key('detail-row-$i'),
    label: item.other ? otherCategoriesName : item.category,
    value: formatKopecks(item.amountKopecks),
    color: ChartColors.category(i, other: item.other),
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

// ---- Кто должен (макет 4)

class ReceivablesDetailScreen extends StatelessWidget {
  const ReceivablesDetailScreen({super.key});

  @override
  Widget build(BuildContext context) => ChartDetailPage(
    title: receivablesCardTitle,
    subtitle: _asOfSubtitle(
      context.watch<ChartCubit<AgingChart>>().state.data?.asOf,
    ),
    onRefresh: context.read<ChartCubit<AgingChart>>().refresh,
    children: [
      DetailData<ChartCubit<AgingChart>, AgingChart>(
        builder: (_, chart) => _AgingDetailBody(chart: chart),
      ),
    ],
  );
}

class _AgingDetailBody extends StatelessWidget {
  const _AgingDetailBody({required this.chart});

  final AgingChart chart;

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
    Color colorOf(String key) =>
        ChartColors.aging[key] ?? ChartColors.otherCategory;
    // все корзины отчёта, включая «не просрочено», «без срока» и «неизвестно»: сумма сходится с итогом
    final buckets = [
      for (final b in chart.buckets)
        if (b.amountKopecks > 0) b,
    ];
    final overdue = chart.overdueKopecks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DetailCard(
          children: [
            _spoken(chart.speechText, [
              ChartCaption(receivablesTotalLabel, secondary: true),
              ChartBigNumber(formatKopecks(chart.totalKopecks)),
              const SizedBox(height: 4),
              ChartCaption(chart.summaryText),
              const SizedBox(height: 12),
              SegmentedBar(
                segments: scaleSegments([
                  for (final b in buckets)
                    BarSegment(b.amountKopecks, colorOf(b.key)),
                ]),
              ),
            ]),
          ],
        ),
        _gap,
        DetailCard(
          title: receivablesByAgeTitle,
          children: [
            for (var i = 0; i < buckets.length; i++)
              DetailValueRow(
                key: Key('detail-row-$i'),
                label: agingBucketLabel(buckets[i].key),
                value: formatKopecks(buckets[i].amountKopecks),
                color: colorOf(buckets[i].key),
                notes: [countText(buckets[i].count)],
              ),
            if (overdue != null)
              DetailValueRow(
                key: const Key('detail-overdue'),
                label: receivablesOverdueLabel,
                value: formatKopecks(overdue),
              ),
          ],
        ),
      ],
    );
  }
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
    final unit = axisUnitFor([for (final w in chart.weeks) w.amountKopecks]);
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
                BarChartView(
                  groups: [
                    for (var i = 0; i < chart.weeks.length; i++)
                      BarGroup(
                        label: labels[i],
                        values: [chart.weeks[i].amountKopecks],
                        unknownAbove: chart.weeks[i].unknownAmountCount > 0,
                      ),
                  ],
                  colors: const [ChartColors.payment],
                  unit: unit,
                  showValues: true,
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
                label:
                    '${formatDayMonth(chart.weeks[i].from)} — ${formatDayMonth(chart.weeks[i].to)}',
                value: formatKopecks(chart.weeks[i].amountKopecks),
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
                  value: formatKopecks(overdue),
                  notes: [countText(chart.overdueCount)],
                ),
              if (undated != null)
                DetailValueRow(
                  key: const Key('detail-undated'),
                  label: paymentsUndatedLabel,
                  value: formatKopecks(undated),
                  notes: [countText(chart.undatedCount)],
                ),
              if (chart.unknownAmountCount > 0)
                DetailValueRow(
                  key: const Key('detail-unknown'),
                  label: paymentsUnknownCountLabel,
                  value: countText(chart.unknownAmountCount),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
