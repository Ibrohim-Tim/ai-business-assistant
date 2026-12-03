import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';

import 'package:go_router/go_router.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/skeleton_layouts.dart';
import '../../../app/pull_to_refresh.dart';
import '../../../app/router.dart'
    show
        DetailOrigin,
        chartsDebtorsPath,
        chartsPathRoot,
        chartsReceivablesPath,
        homeDebtorsPath,
        homePathRoot,
        homeReceivablesPath;
import '../../../app/section_problem.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/compact_money.dart';
import '../../../core/format/money.dart';
import '../../../core/state/section.dart';
import '../bloc/chart_cubit.dart';
import '../../overview/ui/overview_messages.dart' show overviewTitle;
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

/// Откуда открыты подробности: роутер кладёт его над страницей по префиксу пути (`/home/…` — «Обзор», `/charts/…` — «Графики»).
/// Без роутера (виджет-тесты экрана) подразумеваются «Графики».
class DetailOriginScope extends InheritedWidget {
  const DetailOriginScope({
    super.key,
    required this.origin,
    required super.child,
  });

  final DetailOrigin origin;

  static DetailOrigin of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DetailOriginScope>()?.origin ??
      DetailOrigin.charts;

  @override
  bool updateShouldNotify(DetailOriginScope old) => origin != old.origin;
}

/// Кнопка «назад» на экране подробностей: видимая подпись, подпись для чтения с экрана и куда вести, если под экраном нет другой
/// страницы. По умолчанию (`null`) берётся по происхождению: «Обзор» или «Графики». Список должников указывает «Кто должен».
class DetailBack {
  const DetailBack({
    required this.label,
    required this.semanticLabel,
    required this.fallbackPath,
  });

  final String label;
  final String semanticLabel;
  final String fallbackPath;

  /// «‹ Кто должен» с запасным переходом на дебиторку того же происхождения.
  factory DetailBack.receivables(DetailOrigin origin) => DetailBack(
    label: receivablesCardTitle,
    semanticLabel: backToReceivablesLabel,
    fallbackPath: origin == DetailOrigin.overview
        ? homeReceivablesPath
        : chartsReceivablesPath,
  );

  factory DetailBack.origin(DetailOrigin origin) =>
      origin == DetailOrigin.overview
      ? const DetailBack(
          label: overviewTitle,
          semanticLabel: backToOverviewLabel,
          fallbackPath: homePathRoot,
        )
      : const DetailBack(
          label: chartsTitle,
          semanticLabel: backToChartsLabel,
          fallbackPath: chartsPathRoot,
        );
}

/// Назад из подробностей: на экран, откуда они открыты. Если под экраном нет другой страницы (переход по ссылке), переход на
/// [fallback] (по умолчанию «Обзор» или вкладка «Графики» по происхождению).
void closeChartDetail(BuildContext context, {String? fallback}) {
  if (context.canPop()) {
    context.pop();
  } else {
    context.go(
      fallback ??
          (DetailOriginScope.of(context) == DetailOrigin.overview
              ? homePathRoot
              : chartsPathRoot),
    );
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
    this.back,
  });

  final String title;
  final String? subtitle;

  /// Кнопка «назад»; `null` — по происхождению подробностей.
  final DetailBack? back;
  final List<Widget> children;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: PullToRefresh(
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
              Align(
                alignment: Alignment.centerLeft,
                child: _BackButton(back: back),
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

/// «‹ Графики» или «‹ Обзор» (по тому, откуда открыты подробности): область нажатия не меньше 48 в обе стороны, для чтения с
/// экрана — «Назад к графикам» или «Назад к обзору».
class _BackButton extends StatelessWidget {
  const _BackButton({this.back});

  final DetailBack? back;

  @override
  Widget build(BuildContext context) {
    final target = back ?? DetailBack.origin(DetailOriginScope.of(context));
    void close() => closeChartDetail(context, fallback: target.fallbackPath);
    return Semantics(
      container: true,
      button: true,
      label: context.masked(target.semanticLabel),
      excludeSemantics: true,
      onTap: close,
      child: InkWell(
        key: const Key('detail-back'),
        onTap: close,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.chevron_left_rounded,
                size: 28,
                color: context.palette.accent,
              ),
              CappedScale(
                child: Text(
                  target.label,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: context.palette.accent,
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
    decoration: cardDecoration(context),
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
    this.semanticLabel,
    this.onOpen,
  });

  final String label;
  final String value;

  /// Подпись для чтения с экрана вместо склейки текстов строки (например, полное имя, когда на экране оно обрезано).
  final String? semanticLabel;

  /// Строка ведёт дальше (список должников корзины): справа шеврон «›», нажимается вся строка (не ниже 48), для чтения с экрана
  /// кнопка с подсказкой «Открыть список».
  final VoidCallback? onOpen;

  /// Дополнительные строки значений под основной (прошлый период, изменение, примечание).
  final List<String> notes;

  /// Цветной квадрат слева (соответствие полосе).
  final Color? color;

  /// Доля 0…1 для тонкой полосы под строкой (только для глаза, из семантики исключена).
  final double? bar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = Column(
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
                          border: Border.all(
                            color: context.chartColors.outline,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  // Название всегда переносится целиком: ничего не обрезается и не заменяется многоточием (правило проекта).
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
    );
    final open = onOpen;
    final Widget body = open == null
        ? Padding(padding: const EdgeInsets.only(top: 10), child: content)
        : Padding(
            padding: const EdgeInsets.only(top: 4),
            child: InkWell(
              onTap: open,
              borderRadius: BorderRadius.circular(8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: content),
                    const SizedBox(width: 8),
                    ExcludeSemantics(
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 24,
                        color: context.palette.accent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
    final spoken = semanticLabel;
    if (spoken != null) {
      return Semantics(
        container: true,
        button: open != null,
        hint: open == null ? null : openListHint,
        onTap: open,
        label: context.masked(spoken),
        excludeSemantics: true,
        child: body,
      );
    }
    return MergeSemantics(
      child: open == null
          ? body
          : Semantics(
              button: true,
              hint: openListHint,
              onTap: open,
              child: body,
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
          Container(color: context.chartColors.grid),
          FractionallySizedBox(
            widthFactor: share.clamp(0.0, 1.0),
            child: Container(color: color ?? context.chartColors.line),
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
    this.skeleton = const DetailSkeleton(),
  });

  final Widget Function(BuildContext context, T data) builder;

  /// Заглушка загрузки по форме содержимого экрана (в карточке под настоящим заголовком экрана).
  final Widget skeleton;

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
        return DetailCard(children: [skeleton]);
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
        skeleton: const DetailSkeleton(areaHeight: 200, rows: 5),
      ),
    ],
  );
}

/// Строка корзины ведёт в список должников: известный ключ и в корзине что-то есть. Пустая корзина и неизвестный ключ без нажатия.
bool _opensDebtors(AgingBucket b) =>
    agingBucketKeys.contains(b.key) && b.amountKopecks > 0 && b.count > 0;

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
        context.chartColors.aging[key] ?? context.chartColors.otherCategory;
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
                label: context.masked(agingBucketLabel(buckets[i].key)),
                value: context.masked(formatKopecks(buckets[i].amountKopecks)),
                color: colorOf(buckets[i].key),
                notes: [countText(buckets[i].count)],
                // в списке открывается только непустая корзина из шести известных; пустой строки с шевроном не бывает
                onOpen: _opensDebtors(buckets[i])
                    ? () => context.go(
                        DetailOriginScope.of(context) == DetailOrigin.overview
                            ? homeDebtorsPath(buckets[i].key)
                            : chartsDebtorsPath(buckets[i].key),
                      )
                    : null,
              ),
            if (overdue != null)
              DetailValueRow(
                key: const Key('detail-overdue'),
                label: receivablesOverdueLabel,
                value: context.masked(formatKopecks(overdue)),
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
