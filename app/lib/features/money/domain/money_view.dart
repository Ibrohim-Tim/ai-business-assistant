/// Тексты и расчёты экрана «Деньги»: вердикт, диапазон, подписи дат. Чистые функции без виджетов; числа и даты приходят от
/// сервера, здесь только их запись словами (ничего не пересчитывается).
library;

import '../../../core/format/calendar_date.dart';
import '../../../core/format/compact_money.dart';
import '../../../core/format/money.dart';
import '../data/money_models.dart';

const String _nbsp = '\u{A0}';

/// Целые рубли без копеек: «1 381 581 ₽», минус 11 265 ₽ с настоящим минусом. Копейки в прогнозе были бы ложной точностью. Половина округляется от нуля.
String formatWholeRubles(int kopecks) {
  final rubles = (kopecks.abs() + 50) ~/ 100;
  return formatKopecks(
    kopecks < 0 && rubles != 0 ? -rubles * 100 : rubles * 100,
  );
}

/// Сокращённая сумма: «2,41 млн ₽» (от миллиона), «380 тыс. ₽» (от 10 000 ₽), иначе целые рубли. Единица у каждой суммы своя
/// и всегда с рублём, поэтому «Скрывать суммы» заменяет её целиком.
String formatCompactRubles(int kopecks) {
  final abs = kopecks.abs();
  if (abs >= AxisUnit.millions.kopecks) {
    return '${formatAxisValue(kopecks, AxisUnit.millions, decimals: 2)}$_nbsp${AxisUnit.millions.label}';
  }
  if (abs >= 10 * AxisUnit.thousands.kopecks) {
    return '${formatAxisValue(kopecks, AxisUnit.thousands)}$_nbsp${AxisUnit.thousands.label}';
  }
  return formatWholeRubles(kopecks);
}

/// «От 1,38 млн ₽ до 2,41 млн ₽»; при равных границах одна сумма.
String formatCompactRange(int low, int high) => low == high
    ? formatCompactRubles(low)
    : 'От ${formatCompactRubles(low)} до ${formatCompactRubles(high)}';

const List<String> _monthsShort = [
  'янв',
  'фев',
  'мар',
  'апр',
  'мая',
  'июн',
  'июл',
  'авг',
  'сен',
  'окт',
  'ноя',
  'дек',
];

/// «29 окт» для оси и коротких строк.
String formatShortDate(CalendarDate d) =>
    '${d.day}$_nbsp${_monthsShort[d.month - 1]}';

DateTime _utc(CalendarDate d) => DateTime.utc(d.year, d.month, d.day);

/// Сколько дней от [from] до [to] (отрицательно, если [to] раньше).
int daysBetween(CalendarDate from, CalendarDate to) =>
    _utc(to).difference(_utc(from)).inDays;

/// Дата через [days] дней после [from].
CalendarDate addDays(CalendarDate from, int days) {
  final d = _utc(from).add(Duration(days: days));
  return CalendarDate(d.year, d.month, d.day);
}

/// Вердикт одной фразой по полям сервера (`verdict`): «Денег хватает на весь период…» или «Возможен кассовый разрыв…».
/// [today] — дата данных: день «сегодня» пишется словом.
String verdictText(ForecastVerdict v, CalendarDate today) {
  final date = v.date == today ? 'сегодня' : formatDayMonth(v.date);
  switch (v.kind) {
    case 'enough':
      return 'Денег хватает на весь период. Минимум: ${formatWholeRubles(v.amount)} ($date).';
    case 'gap_cautious':
      return 'В осторожном сценарии возможен кассовый разрыв с $date, до ${formatWholeRubles(v.amount)}. В ожидаемом денег хватает.';
    case 'gap':
      return 'Возможен кассовый разрыв с $date, до ${formatWholeRubles(v.amount)}.';
  }
  // Незнакомый вид: клиент не придумывает вывод.
  return 'Вывод по прогнозу недоступен.';
}

/// Вердикт со словом об опасности (красная плашка): любой разрыв, в том числе только в осторожном сценарии.
bool verdictIsGap(ForecastVerdict v) =>
    v.kind == 'gap' || v.kind == 'gap_cautious';

/// Самые крупные события для подписей на графике: до [count] штук по убыванию суммы (при равных сумме по дате и названию),
/// затем в порядке дат. Это оценки и известные платежи вместе: резкое падение объясняет любой из них.
List<ForecastEvent> largestEvents(List<ForecastEvent> events, int count) {
  final sorted = [...events]
    ..sort((a, b) {
      final byAmount = b.amount.compareTo(a.amount);
      if (byAmount != 0) return byAmount;
      final byDate = daysBetween(b.date, a.date);
      return byDate != 0 ? byDate : a.label.compareTo(b.label);
    });
  final top = sorted.take(count).toList()
    ..sort((a, b) {
      final byDate = daysBetween(b.date, a.date);
      return byDate != 0 ? byDate : a.label.compareTo(b.label);
    });
  return top;
}

/// Название вида события для подписи («Просрочено», «Налог», «Оценка»).
String eventKindNote(ForecastEvent e) => switch (e.kind) {
  'overdue' => 'Просрочено, срок оплаты оценён',
  'tax' => e.estimated ? 'Налог, сумма оценена' : 'Налог',
  'regular' => 'Оценка по среднему за три месяца',
  _ => e.estimated ? 'Срок оплаты принят по умолчанию' : 'Известный платёж',
};

/// «17 дней» с правильным склонением.
String runwayDaysText(int days) {
  final mod100 = days % 100;
  final mod10 = days % 10;
  final word = mod100 >= 11 && mod100 <= 14
      ? 'дней'
      : mod10 == 1
      ? 'день'
      : mod10 >= 2 && mod10 <= 4
      ? 'дня'
      : 'дней';
  return '$days\u{A0}$word';
}
