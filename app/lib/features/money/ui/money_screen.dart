import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../app/button_label.dart';
import '../../../app/masked_text.dart';
import '../../../app/router.dart'
    show forecastDetailPath, moneyFlowPath, moneyPath, morePath;
import '../../../app/stale_data_notice.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../charts/ui/chart_details.dart'
    show ChartDetailPage, DetailBack, DetailCard, DetailValueRow;
import '../../expenses/ui/expenses_widgets.dart' show OptionSwitch, sectionBody;
import '../bloc/money_cubit.dart';
import '../data/money_models.dart';
import '../domain/money_view.dart';
import 'forecast_chart.dart';

const moneyBackToMoney = DetailBack(
  label: 'Деньги',
  semanticLabel: 'Назад к деньгам',
  fallbackPath: moneyPath,
);
const _moreBack = DetailBack(
  label: 'Ещё',
  semanticLabel: 'Назад к разделу «Ещё»',
  fallbackPath: morePath,
);
const _horizons = [(30, '30 дней'), (60, '60 дней'), (90, '90 дней')];

/// Сколько ближайших событий показывает экран «Деньги»; все события на экране «Прогноз».
const int moneyEventsShown = 3;

class MoneyScreen extends StatelessWidget {
  const MoneyScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ForecastCubit, MoneySelection<int, MoneyForecast>>(
        builder: (context, state) {
          final c = context.read<ForecastCubit>();
          return ChartDetailPage(
            title: 'Деньги',
            back: _moreBack,
            onRefresh: c.load,
            children: [
              OptionSwitch<int>(
                options: _horizons,
                selected: state.key,
                onSelect: c.select,
                label: 'Горизонт прогноза',
                keyOf: (value) => 'money-horizon-$value',
              ),
              const SizedBox(height: cardGap),
              sectionBody(
                state.section,
                onRetry: c.load,
                builder: (data) => data.asOf == null
                    ? MoneyEmpty(data.message)
                    : _MoneyBody(data: data),
              ),
            ],
          );
        },
      );
}

class _MoneyBody extends StatelessWidget {
  const _MoneyBody({required this.data});

  final MoneyForecast data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final low = data.scenarios[0];
    final mid = data.scenarios[1];
    final high = data.scenarios[2];
    final hasReceipts = mid.income != null;
    final end = mid.series.last.date;
    final known = data.events.where((e) => e.kind != 'regular').toList();
    final upcoming = data.events.take(moneyEventsShown).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StaleDataNotice(asOf: data.asOf, bottomGap: cardGap),
        DetailCard(
          title: 'На счетах',
          children: [
            moneyRow(context, 'Остаток', data.balance),
            moneyRow(
              context,
              'Изменение за 30 дней',
              data.change,
              signed: true,
            ),
            Text('Данные на ${formatLongDateBreakable(data.asOf!)}'),
          ],
        ),
        const SizedBox(height: cardGap),
        VerdictPlate(verdict: data.verdict!, asOf: data.asOf!),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'Прогноз остатка',
          children: [
            Text(
              'Остаток на ${formatDayMonth(end)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: context.palette.textSecondary,
              ),
            ),
            Text(
              key: const Key('money-end-range'),
              formatCompactRange(low.endBalance, high.endBalance),
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              key: const Key('money-end-expected'),
              'Ожидаемо: ${formatCompactRubles(mid.endBalance)}',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            if (!hasReceipts) ...[
              const Text(
                'Нет полных данных о поступлениях за 28 дней: прогноз без них.',
              ),
              const SizedBox(height: 8),
            ],
            ForecastChart(report: data),
            const SizedBox(height: 12),
            FilledButton.tonal(
              key: const Key('money-open-forecast'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              onPressed: () => context.push(
                Uri(
                  path: forecastDetailPath,
                  queryParameters: {'horizon': '${data.horizon}'},
                ).toString(),
              ),
              child: const ButtonLabel('Как посчитан прогноз'),
            ),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'Ближайшие события',
          children: [
            if (upcoming.isEmpty) const Text('Событий в этом периоде нет'),
            for (final event in upcoming) eventRow(context, event),
            if (upcoming.isNotEmpty)
              TextButton(
                key: const Key('money-all-events'),
                style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  alignment: Alignment.centerLeft,
                ),
                onPressed: () => context.push(
                  Uri(
                    path: forecastDetailPath,
                    queryParameters: {'horizon': '${data.horizon}'},
                  ).toString(),
                ),
                child: const ButtonLabel(
                  'Все события',
                  alignment: Alignment.centerLeft,
                ),
              ),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'Ключевые цифры',
          children: [
            DetailValueRow(
              label: 'Запас хода',
              value: data.runway == null
                  ? 'Нет данных'
                  : runwayDaysText(data.runway!),
            ),
            moneyRow(
              context,
              'Известные платежи',
              known.fold<int>(0, (sum, e) => sum + e.amount),
            ),
            moneyRow(context, 'Ожидаемые поступления', mid.income),
            if (data.withdrawals case final amount? when amount != 0)
              DetailValueRow(
                label: 'Изъято из кассы (30 дн.)',
                value: context.masked(formatWholeRubles(amount)),
                onOpen: () => context.push('$moneyFlowPath?show=withdrawals'),
              ),
          ],
        ),
        const SizedBox(height: cardGap),
        OutlinedButton(
          key: const Key('money-open-flow'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
          onPressed: () => context.push(moneyFlowPath),
          child: const ButtonLabel('Движение денег'),
        ),
        const SizedBox(height: cardGap),
        Disclaimer(data.disclaimer),
      ],
    );
  }
}

/// Главный ответ экрана: одна фраза. Разрыв — красная плашка со значком и словами (цвет не единственный признак), «денег хватает» —
/// спокойная карточка.
class VerdictPlate extends StatelessWidget {
  const VerdictPlate({super.key, required this.verdict, required this.asOf});

  final ForecastVerdict verdict;
  final CalendarDate asOf;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final gap = verdictIsGap(verdict);
    final text = verdictText(verdict, asOf);
    return Semantics(
      container: true,
      liveRegion: false,
      label: context.masked(text),
      excludeSemantics: true,
      child: Container(
        key: Key(gap ? 'money-negative-warning' : 'money-enough'),
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: gap ? p.error.withValues(alpha: 0.10) : p.card,
          border: Border.all(color: gap ? p.error : p.cardBorder),
          borderRadius: BorderRadius.circular(cardRadius),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                gap ? Icons.warning_amber_rounded : Icons.check_circle_outline,
                color: gap ? p.error : p.accent,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                text,
                key: const Key('money-verdict'),
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MoneyEmpty extends StatelessWidget {
  const MoneyEmpty(this.message, {super.key});
  final String? message;

  @override
  Widget build(BuildContext context) =>
      DetailCard(children: [Text(message ?? 'Данных пока нет')]);
}

/// Оговорка под прогнозом (текст приходит с сервера отдельным полем).
class Disclaimer extends StatelessWidget {
  const Disclaimer(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    key: const Key('money-disclaimer'),
    mask: false,
    style: Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: context.palette.textSecondary),
  );
}

Widget moneyRow(
  BuildContext context,
  String label,
  int? value, {
  bool signed = false,
}) => DetailValueRow(
  label: context.masked(label),
  value: value == null
      ? 'Нет данных'
      : context.masked(
          signed && value > 0
              ? '+${formatWholeRubles(value)}'
              : formatWholeRubles(value),
        ),
);

/// Строка события: кому, сумма со знаком «минус», дата и пометка («Просрочено…», «Оценка…»).
Widget eventRow(BuildContext context, ForecastEvent event) => DetailValueRow(
  label: context.masked(event.label),
  value: context.masked(formatWholeRubles(-event.amount)),
  notes: [formatLongDateBreakable(event.date), eventKindNote(event)],
);
