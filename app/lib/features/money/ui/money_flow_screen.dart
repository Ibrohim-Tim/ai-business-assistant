import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../app/button_label.dart';
import '../../../app/masked_text.dart';
import '../../../app/router.dart' show controlPath, expensesPath;
import '../../../app/stale_data_notice.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../charts/ui/chart_colors.dart';
import '../../../app/ui/detail_page.dart'
    show ChartDetailPage, DetailCard, DetailValueRow;
import '../../../app/ui/option_switch.dart' show OptionSwitch;
import '../bloc/money_cubit.dart';
import '../data/money_models.dart';
import '../domain/money_view.dart';
import 'money_screen.dart'
    show MoneyEmpty, moneyBackToFlow, moneyBackToMoney, moneyRow;
import '../../../app/section_view.dart';

/// «Движение денег»: как менялись деньги на счетах за период (остаток на начало, поступления, платежи, остаток на конец) и почему
/// прибыль не равна изменению остатка.
class MoneyFlowScreen extends StatelessWidget {
  const MoneyFlowScreen({super.key, this.showWithdrawals = false});

  final bool showWithdrawals;

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<MoneyFlowCubit, MoneySelection<String, MoneyFlow>>(
        builder: (context, state) {
          final c = context.read<MoneyFlowCubit>();
          return ChartDetailPage(
            title: 'Движение денег',
            back: moneyBackToMoney,
            onRefresh: c.load,
            children: [
              OptionSwitch<String>(
                options: const [
                  ('this_month', 'Месяц'),
                  ('last_month', 'Прошлый месяц'),
                  ('year', 'Год'),
                ],
                selected: state.key,
                onSelect: c.select,
                label: 'Период движения денег',
                keyOf: (key) => 'money-flow-$key',
              ),
              const SizedBox(height: cardGap),
              SectionView(
                section: state.section,
                onRetry: c.load,
                builder: (data) => data.message != null || data.asOf == null
                    ? MoneyEmpty(data.message)
                    : _FlowBody(data: data, showWithdrawals: showWithdrawals),
              ),
            ],
          );
        },
      );
}

class _FlowBody extends StatelessWidget {
  const _FlowBody({required this.data, required this.showWithdrawals});

  final MoneyFlow data;
  final bool showWithdrawals;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: context.palette.textSecondary,
    );
    final expected = data.profit == null
        ? null
        : data.profit! +
              (data.other ?? 0) +
              (data.cardTransit ?? 0) -
              (data.cash ?? 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StaleDataNotice(asOf: data.asOf, bottomGap: cardGap),
        if (showWithdrawals) ...[
          DetailCard(
            title: 'Изъято из кассы',
            children: [
              moneyRow(context, 'За выбранный период', data.withdrawals),
              const Text('Изъятия показаны отдельно от расходов и прибыли.'),
            ],
          ),
          const SizedBox(height: cardGap),
        ],
        DetailCard(
          title: 'Деньги на счетах',
          children: [
            if (data.from != null && data.to != null)
              Text(
                '${formatDayMonth(data.from!)} — ${formatLongDateBreakable(data.to!)}',
              ),
            if (data.partial)
              Text(
                'Период неполный: показаны данные на доступную дату.',
                style: muted,
              ),
            const SizedBox(height: 8),
            _Waterfall(data: data),
            const SizedBox(height: 8),
            Text(
              'Платежи — всё, что ушло со счетов: расходы, налоги, выплаты собственнику и деньги, внесённые в кассу.',
              style: muted,
            ),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'Почему прибыль и остаток отличаются',
          children: [
            Text(
              profitBridgeText(
                withdrawals: data.withdrawals,
                cash: data.cash,
                other: data.other,
              ),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            moneyRow(context, 'Доходы по учёту', data.income),
            moneyRow(context, 'Расходы по учёту', data.expenses),
            moneyRow(context, 'Прибыль', data.profit, signed: true),
            moneyRow(
              context,
              'Выплаты собственнику, займы, взносы',
              data.other,
              signed: true,
            ),
            if (data.cardTransit case final n? when n != 0)
              moneyRow(
                context,
                'Оплаты картами, ещё не на счёте',
                n,
                signed: true,
              ),
            moneyRow(
              context,
              'Ушло в кассу',
              data.cash == null ? null : -data.cash!,
              signed: true,
            ),
            moneyRow(
              context,
              'Ожидаемое изменение остатка',
              expected,
              signed: true,
            ),
            moneyRow(
              context,
              'Фактическое изменение остатка',
              data.change,
              signed: true,
            ),
            if (data.unexplained case final n? when n != 0)
              moneyRow(context, 'Разница без расшифровки', n, signed: true),
            if (data.receivables != null && data.payables != null) ...[
              const SizedBox(height: 8),
              moneyRow(
                context,
                'Нам должны на конец периода',
                data.receivables,
              ),
              moneyRow(context, 'Мы должны на конец периода', data.payables),
              Text(
                'Неоплаченные счета не входят ни в прибыль, ни в движение денег: они попадут туда после оплаты.',
                style: muted,
              ),
            ],
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('flow-open-expenses'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: () =>
                  context.push(expensesPath, extra: moneyBackToFlow),
              child: const ButtonLabel('Расходы'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('flow-open-control'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: () =>
                  context.push(controlPath, extra: moneyBackToFlow),
              child: const ButtonLabel('Контроль учёта'),
            ),
          ],
        ),
      ],
    );
  }
}

/// Водопад месяца: остаток на начало, плюс поступления, минус платежи, остаток на конец. Полосы только для глаза; каждая строка
/// читается словами со знаком.
class _Waterfall extends StatelessWidget {
  const _Waterfall({required this.data});

  final MoneyFlow data;

  @override
  Widget build(BuildContext context) {
    final colors = context.chartColors;
    final rows = <(String, int?, Color, String)>[
      ('Остаток на начало', data.opening, context.palette.accent, ''),
      ('Поступления на счета', data.receipts, colors.income, '+'),
      ('Платежи со счетов', data.payments, colors.expense, '\u2212'),
      ('Остаток на конец', data.closing, context.palette.accent, ''),
    ];
    final scale = rows.fold<int>(1, (m, r) => math.max(m, (r.$2 ?? 0).abs()));
    return Column(
      key: const Key('money-waterfall'),
      children: [
        for (final r in rows)
          _WaterfallRow(
            label: context.masked(r.$1),
            value: r.$2,
            fraction: r.$2 == null ? 0 : r.$2!.abs() / scale,
            color: r.$3,
            sign: r.$4,
          ),
      ],
    );
  }
}

/// Ширина полосы водопада: доля общей шкалы от ширины дорожки; нуль и «нет данных» без полосы, любое другое значение не уже 4 pt.
double waterfallBarWidth(double track, double fraction, int? value) {
  if (value == null || value == 0) return 0;
  return math.min(track, math.max(4, track * fraction));
}

class _WaterfallRow extends StatelessWidget {
  const _WaterfallRow({
    required this.label,
    required this.value,
    required this.fraction,
    required this.color,
    required this.sign,
  });

  final String label;
  final int? value;
  final double fraction;
  final Color color;
  final String sign;

  @override
  Widget build(BuildContext context) {
    final text = value == null
        ? 'Нет данных'
        : sign.isEmpty
        ? formatWholeRubles(value!)
        : '$sign${formatWholeRubles(value!.abs())}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DetailValueRow(label: label, value: text),
          const SizedBox(height: 4),
          // дорожка на всю ширину (общая шкала у четырёх полос), полоса заливается поверх неё; ненулевое значение не уже 4 pt,
          // иначе малое значение рядом с большим выглядело бы чёрточкой
          ExcludeSemantics(
            child: Container(
              key: const Key('waterfall-track'),
              height: 10,
              decoration: BoxDecoration(
                color: context.palette.note,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: context.palette.cardBorder),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LayoutBuilder(
                  builder: (context, c) => Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      key: const Key('waterfall-bar'),
                      width: waterfallBarWidth(c.maxWidth, fraction, value),
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
