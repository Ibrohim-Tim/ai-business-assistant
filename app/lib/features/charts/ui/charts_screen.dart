import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';

import 'package:go_router/go_router.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/pull_to_refresh.dart';
import '../../../app/skeleton_layouts.dart';
import '../../../app/shell.dart' show NavBarScope, navBarHeight;
import '../../../app/tab_title_bar.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../bloc/chart_cubit.dart';
import '../data/charts_api.dart';
import '../../../app/router.dart'
    show
        chartsBalancePath,
        chartsExpensesPath,
        chartsPaymentsPath,
        chartsProfitPath,
        chartsReceivablesPath;
import '../data/charts_models.dart';
import '../../stores/bloc/stores_cubits.dart';
import '../../stores/ui/store_filter.dart';
import 'chart_cards.dart';
import 'charts_messages.dart';

/// Вкладка «Графики» (макет 1): заголовок, «Данные на …», переключатель периода 3/6/12 месяцев, шесть карточек. Каждая карточка
/// грузится и падает сама (свой [ChartCubit]); «Доходы и расходы» и «Прибыль» читают один ряд `cashflow`. Период влияет на
/// остаток и поток; статьи, дебиторка и платежи от него не зависят. Тянуть вниз — обновить все карточки. Карточки «Деньги на счёте», «Расходы по статьям», «Кто должен» и
/// «Платежи на 30 дней» и «Прибыль» ведут в подробности (макеты 2–5 и экран «Прибыль»), у «Доходов и расходов» перехода нет.
class ChartsScreen extends StatefulWidget {
  const ChartsScreen({super.key});

  @override
  State<ChartsScreen> createState() => _ChartsScreenState();
}

class _ChartsScreenState extends State<ChartsScreen> {
  /// Период берётся из Cubit остатка: экран, открытый заново, показывает тот период, за который уже загружены данные.
  late int _months;
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _months = context.read<ChartCubit<BalanceChart>>().months;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Смена магазина общего фильтра: заново только ряды, которые от него зависят.
  Future<void> _reloadForStore() => Future.wait([
    context.read<ChartCubit<CashflowChart>>().refresh(),
    context.read<ChartCubit<ExpensesChart>>().refresh(),
    context.read<ExpensesLastMonthCubit>().refresh(),
  ]);

  Future<void> _refresh() => Future.wait([
    context.read<ChartCubit<BalanceChart>>().refresh(),
    context.read<ChartCubit<CashflowChart>>().refresh(),
    context.read<ChartCubit<ExpensesChart>>().refresh(),
    context.read<ChartCubit<AgingChart>>().refresh(),
    context.read<ChartCubit<PaymentsChart>>().refresh(),
  ]);

  void _selectMonths(int months) {
    setState(() => _months = months);
    context.read<ChartCubit<BalanceChart>>().setMonths(months);
    context.read<ChartCubit<CashflowChart>>().setMonths(months);
  }

  @override
  Widget build(BuildContext context) {
    final body = Scaffold(
      body: SafeArea(
        child: TabTitleOverlay(
          title: chartsTitle,
          controller: _scroll,
          child: PullToRefresh(
            onRefresh: _refresh,
            child: ListView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              // Пока поверх вкладки подробности (панель вкладок скрыта), окно списка выше на высоту панели: тот же запас снизу держит
              // длину прокрутки прежней, и «назад» возвращает список на то же место (как на «Обзоре»).
              padding: EdgeInsets.fromLTRB(
                screenPadding,
                20,
                screenPadding,
                24 + (NavBarScope.visibleOf(context) ? 0 : navBarHeight),
              ),
              children: [
                const _Header(),
                // общий фильтр магазина: доходы, расходы, прибыль и расходы по статьям делятся по магазину, остальное по всей компании
                if (StoreFilterBar.available(context))
                  const StoreScopeBlock(
                    note: 'доходы, расходы, прибыль и статьи расходов по нему, остальное по всей компании.',
                  ),
                const SizedBox(height: cardGap),
                PeriodChips(selected: _months, onSelected: _selectMonths),
                const SizedBox(height: cardGap),
                ChartSectionCard<BalanceChart>(
                  key: const Key('chart-balance'),
                  title: balanceCardTitle,
                  companyOnly: true,
                  builder: _balance,
                  onOpen: () => context.go(chartsBalancePath),
                  openKey: const Key('detail-open-balance'),
                ),
                const SizedBox(height: cardGap),
                const ChartSectionCard<CashflowChart>(
                  key: Key('chart-income-expenses'),
                  title: incomeExpensesCardTitle,
                  builder: _incomeExpenses,
                  skeleton: ChartCardSkeleton(areaHeight: 200, rows: 3),
                ),
                const SizedBox(height: cardGap),
                ChartSectionCard<CashflowChart>(
                  key: const Key('chart-profit'),
                  title: profitCardTitle,
                  builder: _profit,
                  onOpen: () => context.go(chartsProfitPath),
                  openKey: const Key('detail-open-profit'),
                ),
                const SizedBox(height: cardGap),
                ChartSectionCard<ExpensesChart>(
                  key: const Key('chart-expenses'),
                  title: expensesCardTitle,
                  builder: _expenses,
                  skeleton: const ChartCardSkeleton(areaHeight: 0, rows: 7),
                  onOpen: () => context.go(chartsExpensesPath),
                  openKey: const Key('detail-open-expenses'),
                ),
                const SizedBox(height: cardGap),
                ChartSectionCard<AgingChart>(
                  key: const Key('chart-receivables'),
                  title: receivablesCardTitle,
                  companyOnly: true,
                  builder: _aging,
                  skeleton: const ChartCardSkeleton(areaHeight: 0, rows: 6),
                  onOpen: () => context.go(chartsReceivablesPath),
                  openKey: const Key('detail-open-receivables'),
                ),
                const SizedBox(height: cardGap),
                ChartSectionCard<PaymentsChart>(
                  key: const Key('chart-payments'),
                  title: paymentsCardTitle,
                  companyOnly: true,
                  builder: _payments,
                  onOpen: () => context.go(chartsPaymentsPath),
                  openKey: const Key('detail-open-payments'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!StoreFilterBar.available(context)) return body;
    return BlocListener<StoreFilterCubit, Set<String>>(
      listener: (context, _) => _reloadForStore(),
      child: body,
    );
  }
}

Widget _balance(BuildContext _, BalanceChart c) => BalanceCardBody(chart: c);
Widget _incomeExpenses(BuildContext _, CashflowChart c) =>
    IncomeExpensesCardBody(chart: c);
Widget _profit(BuildContext _, CashflowChart c) => ProfitCardBody(chart: c);
Widget _expenses(BuildContext _, ExpensesChart c) => ExpensesCardBody(chart: c);
Widget _aging(BuildContext _, AgingChart c) => AgingCardBody(chart: c);
Widget _payments(BuildContext _, PaymentsChart c) => PaymentsCardBody(chart: c);

/// Самая поздняя дата данных среди уже загруженных карточек (у всех она одна, пока синхронизация не пишет между запросами).
CalendarDate? _latestAsOf(BuildContext context) {
  final all = <CalendarDate?>[
    context.watch<ChartCubit<BalanceChart>>().state.data?.asOf,
    context.watch<ChartCubit<CashflowChart>>().state.data?.asOf,
    context.watch<ChartCubit<ExpensesChart>>().state.data?.asOf,
    context.watch<ChartCubit<AgingChart>>().state.data?.asOf,
    context.watch<ChartCubit<PaymentsChart>>().state.data?.asOf,
  ];
  int order(CalendarDate d) => d.year * 10000 + d.month * 100 + d.day;
  CalendarDate? best;
  for (final d in all) {
    if (d == null) continue;
    if (best == null || order(d) > order(best)) best = d;
  }
  return best;
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final asOf = _latestAsOf(context);
    return CappedScale(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            header: true,
            child: Text(
              chartsTitle,
              key: const Key('charts-title'),
              style: theme.textTheme.headlineLarge,
            ),
          ),
          if (asOf != null) ...[
            const SizedBox(height: 4),
            Text(
              chartsAsOfText(asOf),
              key: const Key('charts-as-of'),
              style: theme.subtitle,
            ),
          ],
        ],
      ),
    );
  }
}

/// Переключатель периода «3 мес / 6 мес / 12 мес» (макет): выбранный залит акцентом, остальные с рамкой; цель касания не
/// меньше 48; кнопки переносятся на следующую строку на крупном шрифте.
class PeriodChips extends StatelessWidget {
  const PeriodChips({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final months in chartMonthChoices)
        // выбранный период отмечается в семантике и сливается с самой кнопкой (одна запись: «6 мес, кнопка, выбрано»)
        MergeSemantics(
          child: Semantics(
            selected: months == selected,
            child: _chip(months, months == selected),
          ),
        ),
    ],
  );

  Widget _chip(int months, bool isSelected) {
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(64, 48)),
      shape: const WidgetStatePropertyAll(StadiumBorder()),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      ),
    );
    final label = ButtonLabel(monthsChoiceLabel(months));
    return isSelected
        ? FilledButton(
            key: Key('period-$months'),
            style: style,
            onPressed: () => onSelected(months),
            child: label,
          )
        : OutlinedButton(
            key: Key('period-$months'),
            style: style,
            onPressed: () => onSelected(months),
            child: label,
          );
  }
}
