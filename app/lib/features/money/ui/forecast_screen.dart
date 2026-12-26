import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';
import '../../../app/stale_data_notice.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../app/ui/detail_page.dart'
    show ChartDetailPage, DetailCard, DetailValueRow;
import '../../../app/ui/option_switch.dart' show OptionSwitch;
import '../bloc/money_cubit.dart';
import '../data/money_models.dart';
import '../domain/money_view.dart';
import 'money_screen.dart'
    show
        Disclaimer,
        MoneyEmpty,
        MoneyNumbers,
        eventRow,
        moneyBackToMoney,
        moneyHowText,
        moneyRow;
import '../../../app/section_view.dart';

/// «Расчёт прогноза»: выбранный сценарий по шагам, откуда берётся разброс между сценариями, все события, что учтено и что нет.
class ForecastScreen extends StatefulWidget {
  const ForecastScreen({super.key});

  @override
  State<ForecastScreen> createState() => _ForecastScreenState();
}

class _ForecastScreenState extends State<ForecastScreen> {
  var _scenario = 'expected';

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ForecastCubit, MoneySelection<int, MoneyForecast>>(
        builder: (context, state) {
          final c = context.read<ForecastCubit>();
          return ChartDetailPage(
            title: 'Расчёт прогноза',
            back: moneyBackToMoney,
            onRefresh: c.load,
            children: [
              SectionView(
                section: state.section,
                onRetry: c.load,
                builder: (data) => data.asOf == null
                    ? MoneyEmpty(data.message)
                    : _ForecastBody(
                        data: data,
                        scenario: _scenario,
                        onScenario: (key) => setState(() => _scenario = key),
                      ),
              ),
            ],
          );
        },
      );
}

/// Суммы событий по видам: долги поставщикам (в том числе просроченные), налоги, платежи по средним. Вместе равны платежам
/// сценария (`outflow_total`).
({int debts, int taxes, int regular}) eventTotals(List<ForecastEvent> events) {
  var debts = 0, taxes = 0, regular = 0;
  for (final e in events) {
    switch (e.kind) {
      case 'tax':
        taxes += e.amount;
      case 'regular':
        regular += e.amount;
      default:
        debts += e.amount;
    }
  }
  return (debts: debts, taxes: taxes, regular: regular);
}

class _ForecastBody extends StatelessWidget {
  const _ForecastBody({
    required this.data,
    required this.scenario,
    required this.onScenario,
  });

  final MoneyForecast data;
  final String scenario;
  final ValueChanged<String> onScenario;

  @override
  Widget build(BuildContext context) {
    final selected = data.scenarios.firstWhere(
      (s) => s.key == scenario,
      orElse: () => data.scenarios[1],
    );
    final totals = eventTotals(data.events);
    final numbers = MoneyNumbers(data);
    final percent = (selected.multiplier * 100).round();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StaleDataNotice(asOf: data.asOf, bottomGap: cardGap),
        OptionSwitch<String>(
          options: [for (final s in data.scenarios) (s.key, s.label)],
          selected: scenario,
          onSelect: onScenario,
          label: 'Сценарий прогноза',
          fitLabels: true,
          keyOf: (key) => 'forecast-scenario-$key',
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'Расчёт на ${horizonWord(data.horizon)}',
          children: [
            moneyRow(
              context,
              'Остаток на ${formatDayMonth(data.asOf!)}',
              data.balance,
            ),
            if (selected.income != null) ...[
              moneyRow(
                context,
                'Поступления: $percent% от среднего за 28 дней',
                selected.income,
              ),
              moneyRow(context, 'В день', selected.dailyIncome),
            ] else
              const DetailValueRow(label: 'Поступления', value: 'Нет данных'),
            moneyRow(context, 'Известные платежи', numbers.known),
            moneyRow(context, 'Минус долги поставщикам', -totals.debts),
            moneyRow(context, 'Минус налоги и взносы', -totals.taxes),
            moneyRow(
              context,
              'Минус зарплата, аренда и другое по средним',
              -totals.regular,
            ),
            moneyRow(
              context,
              'Остаток на ${formatDayMonth(selected.series.last.date)}',
              selected.endBalance,
            ),
            Text(
              'Самый низкий остаток: ${context.masked(formatWholeRubles(selected.minBalance))} (${formatDayMonth(selected.minDate)}).',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: context.palette.textSecondary,
              ),
            ),
          ],
        ),
        const SizedBox(height: cardGap),
        _Spread(data: data),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'События',
          children: [
            if (data.events.isEmpty) const Text('Событий в этом периоде нет'),
            for (final event in data.events) eventRow(context, event),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'Как посчитано',
          children: [Text(moneyHowText, mask: false)],
        ),
        // пустой список — нет карточки: заголовок без строк ничего не утверждает, но и места занимать нечему
        if (data.included.isNotEmpty) ...[
          const SizedBox(height: cardGap),
          DetailCard(
            title: 'Что учтено',
            children: [for (final item in data.included) Text('• $item')],
          ),
        ],
        if (data.excluded.isNotEmpty) ...[
          const SizedBox(height: cardGap),
          DetailCard(
            title: 'Не учтено',
            children: [for (final item in data.excluded) Text('• $item')],
          ),
        ],
        const SizedBox(height: cardGap),
        Disclaimer(data.disclaimer),
      ],
    );
  }
}

/// Откуда разброс между сценариями: платежи одни и те же, меняются только поступления (80 %, 100 % и 120 % среднего за 28 дней).
class _Spread extends StatelessWidget {
  const _Spread({required this.data});

  final MoneyForecast data;

  @override
  Widget build(BuildContext context) {
    final low = data.scenarios[0];
    final mid = data.scenarios[1];
    final high = data.scenarios[2];
    final theme = Theme.of(context);
    final payments = mid.outflow;
    return DetailCard(
      title: 'Откуда разброс',
      children: [
        Text(
          'Платежи одинаковы во всех сценариях. Сценарии различаются только поступлениями: расчёт берёт среднее поступлений за три последних полных месяца (в пересчёте на 28 дней; если по какому-то дню цифры по счетам нет, за последние 28 дней) и умножает на коэффициент.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 8),
        moneyRow(context, 'Платежи за период', -payments),
        if (data.receiptsWindow != null)
          moneyRow(
            context,
            'Поступления за последние 28 дней',
            data.receiptsWindow,
          ),
        for (final s in [low, mid, high])
          DetailValueRow(
            label: context.masked(
              '${s.label}: ${(s.multiplier * 100).round()}%',
            ),
            value: s.income == null
                ? 'Нет данных'
                : context.masked(formatWholeRubles(s.income!)),
            notes: [
              'Остаток на ${formatDayMonth(s.series.last.date)}: ${context.masked(formatWholeRubles(s.endBalance))}',
            ],
          ),
        if (low.income != null && high.income != null) ...[
          const SizedBox(height: 4),
          Text(
            'Разница между крайними сценариями: ${context.masked(formatWholeRubles(high.endBalance - low.endBalance))}. Это разница поступлений за период: ${context.masked(formatWholeRubles(high.income!))} минус ${context.masked(formatWholeRubles(low.income!))}.',
            style: theme.textTheme.bodyMedium,
          ),
        ],
        const SizedBox(height: 4),
        Text(
          'Коэффициенты — допущение расчёта, а не прогноз выручки.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: context.palette.textSecondary,
          ),
        ),
      ],
    );
  }
}
