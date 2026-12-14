/// Тексты и расчёты экрана «Деньги»: вердикт, диапазон, подписи дат. Чистые функции без виджетов; числа и даты приходят от
/// сервера, здесь только их запись словами (ничего не пересчитывается).
library;

import '../../../core/format/calendar_date.dart';
import '../../../core/format/compact_money.dart';
import '../../../core/format/money.dart';
import '../data/money_models.dart';

const String _nbsp = '\u{A0}';
const String _minus = '\u{2212}';

/// Название экрана, пункта в «Ещё» и ссылок на него.
const String moneyTitle = 'Деньги на счёте';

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

/// Слова горизонта в подзаголовке и на кнопках: «месяц», «2 месяца», «3 месяца» (внутри и в запросах остаются 30, 60 и 90).
String horizonWord(int horizon) => switch (horizon) {
  60 => '2 месяца',
  90 => '3 месяца',
  _ => 'месяц',
};

/// Метка кнопки горизонта: «Месяц», «2 месяца», «3 месяца».
String horizonButton(int horizon) =>
    horizon == 30 ? 'Месяц' : horizonWord(horizon);

const List<String> _monthsGenitive = [
  'января',
  'февраля',
  'марта',
  'апреля',
  'мая',
  'июня',
  'июля',
  'августа',
  'сентября',
  'октября',
  'ноября',
  'декабря',
];

/// Подзаголовок экрана: «История с ноября и прогноз на месяц вперёд». Месяц начала берётся из первой точки нарисованной истории.
String moneySubtitle({required int horizon, CalendarDate? historyStart}) {
  final tail = 'прогноз на ${horizonWord(horizon)} вперёд';
  return historyStart == null
      ? 'Прогноз на ${horizonWord(horizon)} вперёд'
      : 'История с ${_monthsGenitive[historyStart.month - 1]} и $tail';
}

/// Сколько дней истории рисуется слева от «сегодня»: последняя половина горизонта (14, 30 и 45 дней).
int historyDaysFor(int horizon) => switch (horizon) {
  60 => 30,
  90 => 45,
  _ => 14,
};

const int _million = 100000000; // копеек в миллионе рублей
const int _tenthMillion = 10000000;

/// Число и единица суммы для крупной фразы: от 999 950 ₽ в миллионах с одним знаком, меньше в тысячах рублей целыми, ноль в рублях.
({String number, String unit}) _phrasePart(int kopecks) {
  final abs = kopecks.abs();
  if (abs >= _million - 50000) {
    final t = (abs + _tenthMillion ~/ 2) ~/ _tenthMillion;
    return (
      number: '${kopecks < 0 ? _minus : ''}${t ~/ 10},${t % 10}',
      unit: AxisUnit.millions.label,
    );
  }
  final k = (abs + 50000) ~/ 100000;
  if (k == 0) return (number: '0', unit: AxisUnit.rubles.label);
  return (
    number: '${kopecks < 0 ? _minus : ''}$k',
    unit: AxisUnit.thousands.label,
  );
}

/// Сумма для крупной фразы и подписей графика: от миллиона в миллионах с одним знаком («−5,1 млн ₽»), меньше миллиона в тысячах
/// рублей целыми («232 тыс. ₽»), ноль «0 ₽». Половины округляются от нуля.
String formatTenthMillions(int kopecks) {
  final p = _phrasePart(kopecks);
  return '${p.number}$_nbsp${p.unit}';
}

/// «от −5,5 до −4,8 млн ₽»: единица один раз в конце, когда у обеих границ она общая; при разных единицах у каждой своя. Равные
/// после округления границы называются одним числом.
String formatPhraseRange(int low, int high) {
  final a = _phrasePart(low);
  final b = _phrasePart(high);
  if (a.number == b.number && a.unit == b.unit) {
    return formatTenthMillions(low);
  }
  if (a.unit == b.unit) return 'от ${a.number} до ${b.number}$_nbsp${a.unit}';
  return 'от ${formatTenthMillions(low)} до ${formatTenthMillions(high)}';
}

/// Пояснение к «Почему прибыль и остаток отличаются»: что стоит между прибылью и остатком называется только из того, что есть у клиента
/// в периоде (выплаты собственнику, деньги в кассе, прочие движения денег). Нет ни одного движения: только определения.
String profitBridgeText({int? withdrawals, int? cash, int? other}) {
  const base =
      'Прибыль — это доходы минус расходы по учёту. Остаток — деньги на счетах.';
  final parts = [
    if ((withdrawals ?? 0) != 0) 'выплаты собственнику',
    if ((cash ?? 0) != 0) 'деньги в кассе',
    if ((other ?? 0) != 0)
      'прочие движения денег (займы, взносы, основные средства)',
  ];
  if (parts.isEmpty) return base;
  final list = parts.length == 1
      ? parts.single
      : '${parts.sublist(0, parts.length - 1).join(', ')} и ${parts.last}';
  return '$base Между ними стоят $list.';
}
