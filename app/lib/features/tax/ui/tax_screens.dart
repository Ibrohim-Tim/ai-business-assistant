import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../app/masked_text.dart';
import '../../../app/router.dart'
    show morePath, taxCalendarPath, taxPath, taxUsnPath;
import '../../../app/stale_data_notice.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../app/ui/detail_page.dart'
    show ChartDetailPage, DetailBack, DetailCard, DetailValueRow;
import '../../../app/ui/option_switch.dart' show OptionSwitch;
import '../../money/bloc/money_cubit.dart';
import '../../money/ui/money_screen.dart' show Disclaimer, MoneyEmpty;
import '../../expenses/ui/expenses_messages.dart' show reviewTitle;
import '../../messages/bloc/messages_cubit.dart';
import '../../messages/ui/screen_messages.dart';
import '../bloc/tax_cubits.dart';
import '../data/tax_models.dart';
import '../domain/tax_view.dart';
import '../../../app/section_view.dart';

const _moreBack = DetailBack(
  label: 'Ещё',
  semanticLabel: 'Назад к разделу «Ещё»',
  fallbackPath: morePath,
);
const _taxBack = DetailBack(
  label: 'Налоги',
  semanticLabel: 'Назад к налогам',
  fallbackPath: taxPath,
);

/// «Налоги»: ближайший платёж, УСН по периодам нарастающим итогом, оценка за год и список «К проверке у бухгалтера».
class TaxScreen extends StatelessWidget {
  const TaxScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<TaxOverviewCubit, MoneySelection<String, TaxOverview>>(
        builder: (context, state) {
          final c = context.read<TaxOverviewCubit>();
          return ChartDetailPage(
            title: 'Налоги',
            back: _moreBack,
            onRefresh: c.load,
            children: [
              SectionView(
                section: state.section,
                onRetry: c.load,
                builder: (data) => data.asOf == null
                    ? MoneyEmpty(data.message)
                    : _TaxBody(data: data),
              ),
            ],
          );
        },
      );
}

class _TaxBody extends StatelessWidget {
  const _TaxBody({required this.data});

  final TaxOverview data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: context.palette.textSecondary,
    );
    final next = data.nextPayment;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StaleDataNotice(asOf: data.asOf, bottomGap: cardGap),
        DetailCard(
          title: 'Ближайший платёж',
          children: [
            if (next == null)
              const Text('Ближайших платежей в календаре нет.')
            else
              DetailValueRow(
                label: context.masked(next.title),
                value: next.amount == null
                    ? tagLabel(next.tag)
                    : context.maskedRubles(next.amount!),
                notes: [
                  formatLongDateBreakable(next.dueDate),
                  if (next.amount != null) tagLabel(next.tag),
                ],
              ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('tax-open-calendar'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: () => context.push(taxCalendarPath),
              child: const Text('Налоговый календарь', mask: false),
            ),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'УСН за ${data.year} год',
          children: [
            Text(
              data.incomeOnly
                  ? 'Нарастающим итогом с 1 января. Ставка ${formatRate(data.rateBps)} от доходов.'
                  : 'Нарастающим итогом с 1 января. Ставка ${formatRate(data.rateBps)} от доходов минус принимаемые расходы, минимальный налог ${formatRate(data.minTaxBps)} от доходов.',
              style: muted,
            ),
            const SizedBox(height: 8),
            for (final q in data.quarters)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: DetailValueRow(
                  key: Key('tax-period-${q.key}'),
                  label: context.masked(q.label),
                  value: q.status == TaxPeriodStatus.future
                      ? '—'
                      : context.maskedRubles(q.toPay),
                  notes: [
                    periodStatusNote(q),
                    if (q.status != TaxPeriodStatus.future && q.increment > 0)
                      '${q.key == 'year' ? 'Доплата по итогам года' : 'Аванс за период'} (оценка): ${context.maskedRubles(q.increment)}',
                    if (q.status != TaxPeriodStatus.future && q.overpaid > 0)
                      'Прежние авансы больше налога на ${context.maskedRubles(q.overpaid)}: аванс ноль',
                    if (q.minApplies) 'Минимальный налог больше расчётного',
                  ],
                  onOpen: q.status == TaxPeriodStatus.future
                      ? null
                      : () => context.push('$taxUsnPath?period=${q.key}'),
                ),
              ),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'Оценка за год',
          children: [
            DetailValueRow(
              label: 'Налог за год по данным на сегодня',
              value: context.maskedRubles(data.yearEstimate),
              notes: [
                if (data.yearMinApplies)
                  'Минимальный налог больше расчётного: платится он',
              ],
            ),
            if (data.yearExtra > 0 && data.yearDueDate != null)
              DetailValueRow(
                label:
                    'Доплата к ${formatLongDateBreakable(data.yearDueDate!)}',
                value: context.maskedRubles(data.yearExtra),
                notes: const ['Оценка при условии, что авансы уплачены'],
              ),
            if (data.yearOverpaid > 0)
              DetailValueRow(
                key: const Key('tax-year-overpaid'),
                label: 'Прежние авансы больше налога за год',
                value: context.maskedRubles(data.yearOverpaid),
                notes: const [
                  'Доплаты нет. Что делать с излишком, решает бухгалтер',
                ],
              ),
            const SizedBox(height: 8),
            Text(data.paidNote, style: muted),
          ],
        ),
        const SizedBox(height: cardGap),
        const ScreenMessagesCard(title: 'К проверке у бухгалтера'),
        const SizedBox(height: cardGap),
        Disclaimer(data.disclaimer),
      ],
    );
  }
}

/// «Расчёт УСН» по шагам за период нарастающим итогом, с составом расходов: что принято и что не учтено.
class TaxUsnScreen extends StatelessWidget {
  const TaxUsnScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<TaxUsnCubit, MoneySelection<String, TaxUsn>>(
        builder: (context, state) {
          final c = context.read<TaxUsnCubit>();
          return ChartDetailPage(
            title: 'Расчёт УСН',
            back: _taxBack,
            onRefresh: c.load,
            children: [
              OptionSwitch<String>(
                options: taxPeriodOptions,
                selected: state.key,
                onSelect: (period) {
                  c.select(period);
                  context.read<MessagesCubit>().selectPeriod(period);
                },
                label: 'Период расчёта',
                keyOf: (key) => 'tax-usn-$key',
              ),
              const SizedBox(height: cardGap),
              SectionView(
                section: state.section,
                onRetry: c.load,
                builder: (data) => data.asOf == null
                    ? MoneyEmpty(data.message)
                    : _UsnBody(data: data),
              ),
            ],
          );
        },
      );
}

class _UsnBody extends StatelessWidget {
  const _UsnBody({required this.data});

  final TaxUsn data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: context.palette.textSecondary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StaleDataNotice(asOf: data.asOf, bottomGap: cardGap),
        DetailCard(
          title: usnTitle(data),
          children: [
            if (data.from != null && data.to != null)
              Text(
                '${formatDayMonth(data.from!)} — ${formatLongDateBreakable(data.to!)}',
              ),
            if (data.partial)
              Text(
                'Период не закончился: расчёт по данным на последнюю дату.',
                style: muted,
              ),
            const SizedBox(height: 8),
            if (data.vatInIncome > 0) ...[
              // НДС плательщика убран из дохода сервером: показываем доход до и после НДС, приложение ничего не считает
              DetailValueRow(
                key: const Key('tax-usn-income-with-vat'),
                label: 'Поступления с НДС',
                value: context.maskedRubles(data.incomeWithVat),
              ),
              DetailValueRow(
                key: const Key('tax-usn-vat'),
                label: 'НДС в поступлениях',
                value: context.maskedRubles(data.vatInIncome),
                notes: const ['Не входит в доход УСН'],
              ),
            ],
            DetailValueRow(
              label: data.vatInIncome > 0 ? '1. Доходы без НДС' : '1. Доходы',
              value: context.maskedRubles(data.income),
            ),
            if (data.incomeOnly) ...[
              // «Доходы»: расходы налог не уменьшают, шагов про расходы и минимальный налог нет
              DetailValueRow(
                label: '2. Налог ${formatRate(data.rateBps)} от доходов',
                value: context.maskedRubles(data.tax),
              ),
              DetailValueRow(
                key: const Key('tax-usn-topay'),
                label: '3. К уплате за период',
                value: context.maskedRubles(data.toPay),
              ),
              DetailValueRow(
                label: data.period == 'year'
                    ? '4. Доплата по итогам года (оценка)'
                    : '4. Аванс за период (оценка)',
                value: context.maskedRubles(data.increment),
                notes: const ['Налог периода минус уже исчисленные авансы'],
              ),
              if (data.overpaid > 0)
                DetailValueRow(
                  key: const Key('tax-usn-overpaid'),
                  label: 'Прежние авансы больше налога',
                  value: context.maskedRubles(data.overpaid),
                  notes: const [
                    'Аванс ноль. Что делать с излишком, решает бухгалтер',
                  ],
                ),
            ] else ...[
              DetailValueRow(
                label: '2. Расходы по учёту',
                value: context.maskedRubles(data.expenses),
              ),
              DetailValueRow(
                label: '3. Из них принимаются',
                value: context.maskedRubles(data.accepted),
              ),
              DetailValueRow(
                label: '4. База (1 − 3, не меньше нуля)',
                value: context.maskedRubles(data.base),
              ),
              DetailValueRow(
                label: '5. Налог ${formatRate(data.rateBps)} от базы',
                value: context.maskedRubles(data.tax),
              ),
              DetailValueRow(
                label:
                    '6. Минимальный налог ${formatRate(data.minTaxBps)} от доходов',
                value: context.maskedRubles(data.minTax),
              ),
              DetailValueRow(
                key: const Key('tax-usn-topay'),
                label: '7. К уплате за период (большее из 5 и 6)',
                value: context.maskedRubles(data.toPay),
                notes: [
                  if (data.minApplies) 'Минимальный налог больше расчётного',
                ],
              ),
              DetailValueRow(
                label: data.period == 'year'
                    ? '8. Доплата по итогам года (оценка)'
                    : '8. Аванс за период (оценка)',
                value: context.maskedRubles(data.increment),
                notes: const ['Налог периода минус уже исчисленные авансы'],
              ),
              if (data.overpaid > 0)
                DetailValueRow(
                  key: const Key('tax-usn-overpaid'),
                  label: 'Прежние авансы больше налога',
                  value: context.maskedRubles(data.overpaid),
                  notes: const [
                    'Аванс ноль. Что делать с излишком, решает бухгалтер',
                  ],
                ),
            ],
            const SizedBox(height: 8),
            Text(data.paidNote, style: muted),
          ],
        ),
        // «Доходы»: расходы налог не уменьшают, карточек про расходы нет
        if (!data.incomeOnly) ...[
          const SizedBox(height: cardGap),
          DetailCard(
            title: 'Что вошло в расходы',
            children: [
              if (data.included.isEmpty)
                const Text('Принимаемых расходов нет.'),
              for (final l in data.included)
                DetailValueRow(
                  label: context.masked(l.category),
                  value: context.maskedRubles(l.amount),
                ),
            ],
          ),
          const SizedBox(height: cardGap),
          DetailCard(
            title: 'Не учтено',
            children: [
              if (data.excluded.isEmpty) const Text('Всё учтено.'),
              for (final l in data.excluded)
                DetailValueRow(
                  label: context.masked(l.category),
                  value: context.maskedRubles(l.amount),
                ),
              // подсказка про «Расходы» только когда такие платежи есть в списке «Не учтено»
              if (data.excluded.any((l) => l.category == reviewTitle)) ...[
                const SizedBox(height: 4),
                Text(
                  'Платежи без категории проверьте в «Расходах»: после выбора категории расчёт обновится.',
                  style: muted,
                ),
              ],
            ],
          ),
        ],
        const SizedBox(height: cardGap),
        const ScreenMessagesCard(title: 'К проверке у бухгалтера'),
        const SizedBox(height: cardGap),
        Disclaimer(data.disclaimer),
      ],
    );
  }
}
