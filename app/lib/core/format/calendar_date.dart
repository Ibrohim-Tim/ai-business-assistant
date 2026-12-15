import 'package:equatable/equatable.dart';

/// Календарная дата без времени и часового пояса.
///
/// Сервер отдаёт дату строкой `"2006-01-02"` (`reports.Date`). Она разбирается и форматируется по
/// компонентам строки: `DateTime.parse` и локальное время не используются, поэтому «29 сентября» не
/// превращается в 28-е или 30-е из-за пояса телефона или перехода на летнее время.
class CalendarDate extends Equatable {
  const CalendarDate._(this.year, this.month, this.day);

  /// Для тестов и сборки значений; корректность даты проверяет [tryParse].
  factory CalendarDate(int year, int month, int day) {
    final date = tryParse(
      '${year.toString().padLeft(4, '0')}-'
      '${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}',
    );
    if (date == null) {
      throw ArgumentError('Несуществующая дата: $year-$month-$day');
    }
    return date;
  }

  final int year;
  final int month;
  final int day;

  // `\d` в Dart — только ASCII-цифры; `$` — только конец строки (без завершающего перевода строки).
  static final RegExp _pattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  /// Разбирает строго `YYYY-MM-DD` существующей даты; иначе `null`.
  static CalendarDate? tryParse(String text) {
    final match = _pattern.firstMatch(text);
    if (match == null) return null;
    final year = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    if (year < 1 || month < 1 || month > 12) return null;
    if (day < 1 || day > _daysInMonth(year, month)) return null;
    return CalendarDate._(year, month, day);
  }

  static int _daysInMonth(int year, int month) {
    const days = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
    final leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
    return month == 2 && leap ? 29 : days[month - 1];
  }

  /// Число для сравнения дат: больше у более поздней (`ГГГГММДД`).
  int get sortKey => year * 10000 + month * 100 + day;

  @override
  List<Object?> get props => [year, month, day];

  @override
  String toString() => 'CalendarDate($year-$month-$day)';
}

const String _nbsp = '\u{A0}';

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

/// Название месяца (1–12) в родительном падеже: «сентября» («с сентября», «29 сентября»).
String monthGenitive(int month) => _monthsGenitive[month - 1];

/// Краткий месяц (1–12) для даты с числом: «янв», «фев», «мар», «апр», «мая»: май кратко пишется «мая», как в «28 мая».
String monthShortGenitive(int month) => _monthsShortGenitive[month - 1];

/// Краткий месяц (1–12) в именительном падеже для подписи с годом: «янв 2026», «май 2026».
String monthShortNominative(int month) => _monthsShortNominative[month - 1];

const List<String> _monthsShortGenitive = [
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

const List<String> _monthsShortNominative = [
  'янв',
  'фев',
  'мар',
  'апр',
  'май',
  'июн',
  'июл',
  'авг',
  'сен',
  'окт',
  'ноя',
  'дек',
];

/// «29 сентября 2026»: неразрывные пробелы между частями, чтобы дата не рвалась по строкам.
String formatLongDate(CalendarDate date) =>
    '${date.day}$_nbsp${_monthsGenitive[date.month - 1]}$_nbsp${date.year}';

/// «29 сентября 2026» с переносом только перед годом: неразрывный пробел внутри «29 сентября», перед годом обычный. На крупном
/// шрифте строка переносится перед годом, а не рвёт дату посреди слова (та же мысль, что у `LongDateBreakable` сервера).
String formatLongDateBreakable(CalendarDate date) =>
    '${formatDayMonth(date)} ${date.year}';

/// «6 октября»: день и месяц, неразрывный пробел между ними (год не показывается).
String formatDayMonth(CalendarDate date) =>
    '${date.day}$_nbsp${_monthsGenitive[date.month - 1]}';

const List<String> _monthsNominative = [
  'январь',
  'февраль',
  'март',
  'апрель',
  'май',
  'июнь',
  'июль',
  'август',
  'сентябрь',
  'октябрь',
  'ноябрь',
  'декабрь',
];

/// Название месяца (1–12) в именительном падеже: «сентябрь».
String monthNominative(int month) => _monthsNominative[month - 1];
