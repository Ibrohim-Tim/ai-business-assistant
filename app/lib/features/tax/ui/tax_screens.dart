import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../app/masked_text.dart';
import '../../../app/router.dart'
    show morePath, taxCalendarPath, taxPath, taxUsnPath;
import '../../../app/stale_data_notice.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../charts/ui/chart_details.dart'
    show ChartDetailPage, DetailBack, DetailCard, DetailValueRow;
import '../../expenses/ui/expenses_widgets.dart' show OptionSwitch, sectionBody;
import '../../money/bloc/money_cubit.dart';
import '../../money/domain/money_view.dart' show formatWholeRubles;
import '../../money/ui/money_screen.dart' show Disclaimer, MoneyEmpty;
import '../../settings/bloc/settings_cubit.dart';
import '../../settings/ui/settings_messages.dart' show reminderLabel;
import '../../settings/ui/settings_screen.dart' show chooseReminders;
import '../../../core/storage/settings_store.dart';
import '../../expenses/ui/expenses_messages.dart' show reviewTitle;
import '../../messages/bloc/messages_cubit.dart';
import '../../messages/ui/screen_messages.dart';
import '../bloc/tax_cubits.dart';
import '../data/tax_models.dart';
import '../domain/tax_view.dart';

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

String _rub(BuildContext context, int kopecks) =>
    context.masked(formatWholeRubles(kopecks));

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
              sectionBody(
                state.section,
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
                    : _rub(context, next.amount!),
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
              'Нарастающим итогом с 1 января. Ставка ${formatRate(data.rateBps)} от доходов минус принимаемые расходы, минимальный налог ${formatRate(data.minTaxBps)} от доходов.',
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
                      : _rub(context, q.toPay),
                  notes: [
                    periodStatusNote(q),
                    if (q.status != TaxPeriodStatus.future && q.increment > 0)
                      '${q.key == 'year' ? 'Доплата по итогам года' : 'Аванс за период'} (оценка): ${_rub(context, q.increment)}',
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
              value: _rub(context, data.yearEstimate),
              notes: [
                if (data.yearMinApplies)
                  'Минимальный налог больше расчётного: платится он',
              ],
            ),
            if (data.yearExtra > 0 && data.yearDueDate != null)
              DetailValueRow(
                label:
                    'Доплата к ${formatLongDateBreakable(data.yearDueDate!)}',
                value: _rub(context, data.yearExtra),
                notes: const ['Оценка при условии, что авансы уплачены'],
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
              sectionBody(
                state.section,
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
            DetailValueRow(
              label: '1. Доходы',
              value: _rub(context, data.income),
            ),
            DetailValueRow(
              label: '2. Расходы по учёту',
              value: _rub(context, data.expenses),
            ),
            DetailValueRow(
              label: '3. Из них принимаются',
              value: _rub(context, data.accepted),
            ),
            DetailValueRow(
              label: '4. База (1 − 3, не меньше нуля)',
              value: _rub(context, data.base),
            ),
            DetailValueRow(
              label: '5. Налог ${formatRate(data.rateBps)} от базы',
              value: _rub(context, data.tax),
            ),
            DetailValueRow(
              label:
                  '6. Минимальный налог ${formatRate(data.minTaxBps)} от доходов',
              value: _rub(context, data.minTax),
            ),
            DetailValueRow(
              key: const Key('tax-usn-topay'),
              label: '7. К уплате за период (большее из 5 и 6)',
              value: _rub(context, data.toPay),
              notes: [
                if (data.minApplies) 'Минимальный налог больше расчётного',
              ],
            ),
            DetailValueRow(
              label: data.period == 'year'
                  ? '8. Доплата по итогам года (оценка)'
                  : '8. Аванс за период (оценка)',
              value: _rub(context, data.increment),
              notes: const ['Разница с налогом прошлого периода'],
            ),
            const SizedBox(height: 8),
            Text(data.paidNote, style: muted),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'Что вошло в расходы',
          children: [
            if (data.included.isEmpty) const Text('Принимаемых расходов нет.'),
            for (final l in data.included)
              DetailValueRow(
                label: context.masked(l.category),
                value: _rub(context, l.amount),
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
                value: _rub(context, l.amount),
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
        const SizedBox(height: cardGap),
        const ScreenMessagesCard(title: 'К проверке у бухгалтера'),
        const SizedBox(height: cardGap),
        Disclaimer(data.disclaimer),
      ],
    );
  }
}

/// «Налоговый календарь» на шесть месяцев: фильтр «Все / Платежи / Отчёты», метка суммы у каждой строки и переключатель напоминаний.
class TaxCalendarScreen extends StatelessWidget {
  const TaxCalendarScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<TaxCalendarCubit, MoneySelection<String, TaxCalendar>>(
        builder: (context, state) {
          final c = context.read<TaxCalendarCubit>();
          return ChartDetailPage(
            title: 'Налоговый календарь',
            back: _taxBack,
            onRefresh: c.load,
            children: [
              OptionSwitch<String>(
                options: taxCalendarFilters,
                selected: state.key,
                onSelect: c.select,
                label: 'Что показывать в календаре',
                keyOf: (key) => 'tax-calendar-$key',
              ),
              const SizedBox(height: cardGap),
              sectionBody(
                state.section,
                onRetry: c.load,
                builder: (data) => data.asOf == null
                    ? MoneyEmpty(data.message)
                    : _CalendarBody(data: data),
              ),
            ],
          );
        },
      );
}

class _CalendarBody extends StatelessWidget {
  const _CalendarBody({required this.data});

  final TaxCalendar data;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: context.palette.textSecondary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StaleDataNotice(asOf: data.asOf, bottomGap: cardGap),
        const _RemindersRow(),
        const SizedBox(height: cardGap),
        DetailCard(
          title: data.to == null
              ? 'Ближайшие сроки'
              : 'Сроки до ${formatLongDateBreakable(data.to!)}',
          children: [
            if (data.items.isEmpty) const Text('В этом окне сроков нет.'),
            for (final item in data.items)
              DetailValueRow(
                label: context.masked(item.title),
                value: item.amount != null
                    ? _rub(context, item.amount!)
                    : item.isPayment
                    ? tagLabel(item.tag)
                    : 'без суммы',
                notes: [
                  '${formatLongDateBreakable(item.dueDate)}, ${dueNote(item.daysUntilDue)}',
                  if (item.amount != null) tagLabel(item.tag),
                  if (!item.isPayment) 'Отчёт или уведомление',
                ],
              ),
          ],
        ),
        const SizedBox(height: cardGap),
        Text(
          'Известная сумма взята из учёта, оценка — расчёт УСН по данным на сегодня. У отчётов суммы нет.',
          style: muted,
        ),
        const SizedBox(height: 8),
        Disclaimer(data.disclaimer),
      ],
    );
  }
}

/// Напоминания о сроках: то же значение, что в «Настройках» (один `SettingsCubit`, один выбор).
class _RemindersRow extends StatelessWidget {
  const _RemindersRow();

  @override
  Widget build(BuildContext context) => BlocBuilder<SettingsCubit, AppSettings>(
    builder: (context, settings) => Container(
      decoration: cardDecoration(context),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          key: const Key('tax-reminders'),
          title: const Text('Напоминания о сроках', mask: false),
          subtitle: Text(reminderLabel(settings.reminders), mask: false),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => chooseReminders(context),
        ),
      ),
    ),
  );
}
