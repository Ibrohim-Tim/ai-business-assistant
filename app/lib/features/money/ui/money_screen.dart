import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../app/masked_text.dart';
import '../../../app/router.dart'
    show forecastDetailPath, moneyFlowPath, moneyPath, morePath;
import '../../../app/stale_data_notice.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../app/ui/detail_page.dart'
    show ChartDetailPage, DetailBack, DetailCard, DetailValueRow;
import '../../../app/ui/option_switch.dart' show OptionSwitch;
import '../bloc/money_cubit.dart';
import '../data/money_models.dart';
import '../domain/money_view.dart';
import 'forecast_chart.dart';
import '../../../app/section_view.dart';

const moneyBackToMoney = DetailBack(
  label: moneyTitle,
  semanticLabel: 'Назад к деньгам на счёте',
  fallbackPath: moneyPath,
);
const moneyBackToFlow = DetailBack(
  label: 'Движение денег',
  semanticLabel: 'Назад к движению денег',
  fallbackPath: moneyFlowPath,
);
const _moreBack = DetailBack(
  label: 'Ещё',
  semanticLabel: 'Назад к разделу «Ещё»',
  fallbackPath: morePath,
);
const _horizons = [(30, 'Месяц'), (60, '2 месяца'), (90, '3 месяца')];

/// Что учтено в прогнозе; сроки окон (три месяца, четыре недели) — постоянные расчёта сервера.
const String moneyHowText =
    'Учтены известные долги по срокам оплаты, налоговые сроки, регулярные платежи по среднему за 3 месяца и поступления по среднему за 4 недели. Сценарии отличаются только поступлениями; платежи по известным счетам считаются точными.';

/// «Деньги на счёте»: остаток сейчас и ожидаемый на конец горизонта, вердикт, график остатка по дням с тремя сценариями, ключевые
/// цифры и откуда они взяты. Все числа и слова вердикта приходят с сервера.
class MoneyScreen extends StatelessWidget {
  const MoneyScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ForecastCubit, MoneySelection<int, MoneyForecast>>(
        builder: (context, state) {
          final c = context.read<ForecastCubit>();
          final data = state.section.data;
          return ChartDetailPage(
            title: moneyTitle,
            subtitle: moneySubtitle(
              horizon: state.key,
              historyStart: data == null || data.asOf == null
                  ? null
                  : ForecastChartModel(data).startDate,
            ),
            back: _moreBack,
            onRefresh: c.load,
            children: [
              OptionSwitch<int>(
                options: _horizons,
                selected: state.key,
                onSelect: c.select,
                label: 'Заглянуть вперёд',
                keyOf: (value) => 'money-horizon-$value',
              ),
              const SizedBox(height: cardGap),
              SectionView(
                section: state.section,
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

/// Числа, которые называют «Деньги на счёте» и «Расчёт прогноза»: считаются в одном месте, поэтому на двух экранах они одни.
class MoneyNumbers {
  MoneyNumbers(MoneyForecast r)
    : balance = r.balance!,
      endDate = r.scenarios[1].series.last.date,
      endLow = r.scenarios[0].endBalance,
      endExpected = r.scenarios[1].endBalance,
      endHigh = r.scenarios[2].endBalance,
      known = r.events
          .where((e) => e.kind != 'regular')
          .fold<int>(0, (sum, e) => sum + e.amount),
      receipts = r.scenarios[1].income,
      minBalance = r.verdict!.amount,
      minDate = r.verdict!.minDate;

  final int balance;
  final CalendarDate endDate;
  final int endLow, endExpected, endHigh;

  /// Известные платежи за горизонт: долги, налоги и оценки сроков, без регулярных по средним.
  final int known;

  /// Поступления ожидаемого сценария; `null`, если за 28 дней данных неполные.
  final int? receipts;

  /// Самый низкий остаток нижней границы и его день.
  final int minBalance;
  final CalendarDate minDate;
}

/// Запас хода одной строкой: «денег уже не хватает» (разрыв с сегодняшнего дня), «хватит на N дней» или «хватает на весь период».
/// День разрыва берётся из вердикта сервера, чтобы строка не расходилась с плашкой.
({String text, bool danger}) runwayLine(MoneyForecast r) {
  final v = r.verdict!;
  // «Ненадёжен» не обещает «хватает на весь период»: сервер не поручился за прогноз, строка говорит об этом же.
  if (v.kind == 'unreliable') return (text: 'прогноз ненадёжен', danger: false);
  if (!verdictIsGap(v)) return (text: 'хватает на весь период', danger: false);
  final days = daysBetween(r.asOf!, v.date);
  if (days <= 0) return (text: 'денег уже не хватает', danger: true);
  return (text: 'хватит на ${runwayDaysText(days)}', danger: false);
}

class _MoneyBody extends StatelessWidget {
  const _MoneyBody({required this.data});

  final MoneyForecast data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: context.palette.textSecondary,
    );
    final n = MoneyNumbers(data);
    final runway = runwayLine(data);
    final forecastPath = Uri(
      path: forecastDetailPath,
      queryParameters: {'horizon': '${data.horizon}'},
    ).toString();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StaleDataNotice(asOf: data.asOf, bottomGap: cardGap),
        DetailCard(
          children: [
            Text(
              'Сейчас на счёте ${formatWholeRubles(n.balance)}. На ${formatDayMonth(n.endDate)}, скорее всего,',
              style: muted,
            ),
            const SizedBox(height: 4),
            Text(
              key: const Key('money-end-expected'),
              'около ${formatTenthMillions(n.endExpected)}',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              key: const Key('money-end-range'),
              'Диапазон: ${formatPhraseRange(n.endLow, n.endHigh)}',
              style: theme.textTheme.bodyMedium,
            ),
            if (n.receipts == null) ...[
              const SizedBox(height: 8),
              Text(
                'Нет полных данных о поступлениях за 28 дней: прогноз без них.',
                mask: false,
                style: muted,
              ),
            ],
          ],
        ),
        const SizedBox(height: cardGap),
        VerdictPlate(verdict: data.verdict!),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'Остаток по дням',
          children: [ForecastChart(report: data)],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          children: [
            _KeyRow(
              key: const Key('money-runway'),
              label: 'Запас хода',
              value: runway.text,
              danger: runway.danger,
            ),
            _KeyRow(
              key: const Key('money-known-payments'),
              label: 'Известные платежи',
              value: formatTenthMillions(n.known),
            ),
            _KeyRow(
              key: const Key('money-expected-receipts'),
              label: 'Ожидаемые поступления',
              value: n.receipts == null
                  ? 'Нет данных'
                  : formatTenthMillions(n.receipts!),
            ),
            if (data.withdrawals case final amount? when amount != 0)
              _KeyRow(
                key: const Key('money-withdrawals'),
                label: 'Изъято из кассы (30 дн.)',
                value: formatTenthMillions(amount),
                onTap: () => context.push('$moneyFlowPath?show=withdrawals'),
              ),
            _KeyRow(
              key: const Key('money-open-flow'),
              label: 'Движение денег за месяц',
              onTap: () => context.push(moneyFlowPath),
              last: true,
            ),
          ],
        ),
        const SizedBox(height: cardGap),
        DetailCard(
          title: 'Как посчитано',
          children: [
            Text(moneyHowText, mask: false, style: muted),
            const SizedBox(height: 4),
            InkWell(
              key: const Key('money-open-forecast'),
              onTap: () => context.push(forecastPath),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Расчёт по шагам ›',
                    mask: false,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: context.palette.accent,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: cardGap),
        Disclaimer(data.disclaimer),
      ],
    );
  }
}

/// Строка ключевых цифр: название слева, значение справа (красным при [danger]), шеврон, если строка открывает экран.
class _KeyRow extends StatelessWidget {
  const _KeyRow({
    super.key,
    required this.label,
    this.value,
    this.danger = false,
    this.onTap,
    this.last = false,
  });

  final String label;
  final String? value;
  final bool danger;
  final VoidCallback? onTap;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 52),
      child: LayoutBuilder(
        builder: (context, box) => Row(
          children: [
            Expanded(child: Text(label, style: theme.textTheme.bodyLarge)),
            if (value != null) ...[
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * 0.6),
                child: Text(
                  value!,
                  textAlign: TextAlign.right,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: danger ? p.error : null,
                  ),
                ),
              ),
            ],
            if (onTap != null) ...[
              const SizedBox(width: 6),
              Icon(Icons.chevron_right, color: p.textSecondary, size: 20),
            ],
          ],
        ),
      ),
    );
    return Column(
      children: [
        onTap == null ? row : InkWell(onTap: onTap, child: row),
        if (!last) Divider(height: 1, color: p.cardBorder),
      ],
    );
  }
}

/// Главный ответ экрана: плашка по виду вердикта. Разрыв в ожидаемом сценарии — красная, только в осторожном — жёлтая, денег хватает —
/// зелёная и спокойная, «прогноз ненадёжен» — жёлтая с вопросительным значком (прогноз не поручился за «хватает», но и разрыва не нашёл).
/// Во всех есть значок и слова, цвет не единственный признак. Слова и причину считает сервер.
class VerdictPlate extends StatelessWidget {
  const VerdictPlate({super.key, required this.verdict});

  final ForecastVerdict verdict;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final gap = verdict.kind == 'gap';
    final cautious = verdict.kind == 'gap_cautious';
    final unreliable = verdict.kind == 'unreliable';
    final (bg, border, text, icon, key) = gap
        ? (
            p.error.withValues(alpha: 0.12),
            p.error,
            p.text,
            Icons.warning_amber_rounded,
            'money-negative-warning',
          )
        : cautious
        ? (
            p.alertBackground,
            p.alertBorder,
            p.alertText,
            Icons.warning_amber_rounded,
            'money-cautious-warning',
          )
        : unreliable
        ? (
            p.alertBackground,
            p.alertBorder,
            p.alertText,
            Icons.help_outline_rounded,
            'money-unreliable',
          )
        : (
            p.calmBackground,
            p.calmBorder,
            p.calmText,
            Icons.check_circle_outline,
            'money-enough',
          );
    final spoken = [
      verdict.headline,
      verdict.detail,
      verdict.reason,
    ].where((t) => t.isNotEmpty).join(' ');
    return Semantics(
      container: true,
      liveRegion: false,
      label: context.masked(spoken),
      excludeSemantics: true,
      child: Container(
        key: Key(key),
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: bg,
          border: Border.all(color: border),
          borderRadius: BorderRadius.circular(cardRadius),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(icon, color: gap ? p.error : text),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (verdict.headline.isNotEmpty)
                    Text(
                      verdict.headline,
                      key: const Key('money-verdict-headline'),
                      mask: false,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: gap ? p.error : text,
                      ),
                    ),
                  Text(
                    verdict.detail,
                    key: const Key('money-verdict'),
                    style: theme.textTheme.bodyLarge?.copyWith(color: text),
                  ),
                  if (verdict.reason.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      verdict.reason,
                      key: const Key('money-verdict-reason'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: gap ? p.textSecondary : text,
                      ),
                    ),
                  ],
                ],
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

/// Оговорка под прогнозом: серая плашка с текстом сервера (отдельным полем).
class Disclaimer extends StatelessWidget {
  const Disclaimer(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: context.palette.note,
      borderRadius: BorderRadius.circular(cardRadius),
    ),
    child: Text(
      text,
      key: const Key('money-disclaimer'),
      mask: false,
      style: Theme.of(context).textTheme.bodyMedium
          ?.copyWith(color: context.palette.noteText),
    ),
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
