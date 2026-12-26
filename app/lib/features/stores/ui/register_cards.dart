import 'package:flutter/material.dart' hide Text;

import '../../../app/masked_text.dart';
import '../../../app/theme.dart';
import '../../../app/ui/detail_page.dart' show DetailCard, DetailValueRow;
import '../../../core/format/calendar_date.dart';
import '../data/stores_models.dart';

// Выручка по кассе ОФД (docs/design/shift-revenue.md): смены связанных касс, суммы и подписи приходят с сервера, приложение ничего не пересчитывает.
// Выручка по кассе показывается крупно, выручка по продажам второй строкой; они не складываются. Наличные и безналичные показываются, число чеков и
// смен на экран не выводится (сервер их не присылает). Месяц без товарных продаж помечается: прибыль не считается.

/// Подпись выручки по кассе.
const String registerLabel = 'Выручка по кассе (ОФД)';

/// Пометка месяца или периода, где есть касса, а товарных продаж магазина нет.
const String noSalesNote = 'Товарных продаж нет, прибыль не считается';

/// Пояснение под выручкой по кассе: откуда она и чем отличается от выручки по продажам.
const String registerNote =
    'Выручка по кассе ОФД это смены связанных касс, не товарные продажи: себестоимости по ним нет. Две выручки не складываются.';

/// «Данные кассы до 20 июня 2026»: смены кончаются раньше конца периода.
String registerUntilNote(CalendarDate date) =>
    'Данные кассы до ${formatLongDate(date)}';

/// «Наличные 10 000 ₽, безналичные 5 000 ₽».
String registerSplit(BuildContext context, int cash, int card) =>
    'Наличные ${context.maskedRubles(cash)}, безналичные ${context.maskedRubles(card)}';

/// Строки под названием магазина в списке: разбивка кассы, срок данных кассы и вторая строка с выручкой по продажам.
List<String> registerRowNotes(
  BuildContext context,
  RegisterView r,
  int salesRevenue,
) => [
  registerSplit(context, r.cash, r.card),
  if (r.dataUntil != null) registerUntilNote(r.dataUntil!),
  r.salesMissing
      ? noSalesNote
      : 'Выручка по продажам ${context.maskedRubles(salesRevenue)}',
];

/// «2026-07» → «Июль 2026»; нечитаемое значение показывается как есть.
String registerMonthTitle(String month) {
  final parts = month.split('-');
  if (parts.length != 2) return month;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  if (y == null || m == null || m < 1 || m > 12) return month;
  final name = monthNominative(m);
  return '${name[0].toUpperCase()}${name.substring(1)} $y';
}

/// «Магазин»: выручка по кассе по месяцам окна (новые месяцы сверху); месяц без товарных продаж помечен.
class RegisterMonthsCard extends StatelessWidget {
  const RegisterMonthsCard({super.key, required this.data});

  final StoreCard data;

  @override
  Widget build(BuildContext context) {
    if (data.registerMonths.isEmpty) return const SizedBox.shrink();
    final muted = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: context.palette.textSecondary);
    return DetailCard(
      title: 'Выручка по кассе по месяцам',
      children: [
        for (final m in data.registerMonths.reversed)
          DetailValueRow(
            key: Key('register-month-${m.month}'),
            label: registerMonthTitle(m.month),
            value: context.maskedRubles(m.total),
            notes: [
              registerSplit(context, m.cash, m.card),
              if (m.salesMissing) noSalesNote,
            ],
          ),
        const SizedBox(height: 4),
        Text(registerNote, key: const Key('register-note'), style: muted),
      ],
    );
  }
}
