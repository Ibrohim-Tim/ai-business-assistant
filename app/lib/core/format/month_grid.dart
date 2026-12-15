import 'package:equatable/equatable.dart';

import 'calendar_date.dart';

/// Месяц календаря: год и номер месяца (1–12).
class YearMonth extends Equatable implements Comparable<YearMonth> {
  const YearMonth(this.year, this.month)
    : assert(month >= 1 && month <= 12, 'месяц от 1 до 12');

  factory YearMonth.of(CalendarDate date) => YearMonth(date.year, date.month);

  final int year;
  final int month;

  /// Номер месяца от нулевого года: сравнение и сдвиг без переходов через границу года вручную.
  int get index => year * 12 + (month - 1);

  /// Сдвиг на [n] месяцев (отрицательное — назад): декабрь + 1 = январь следующего года.
  YearMonth addMonths(int n) {
    final i = index + n;
    return YearMonth(i ~/ 12, i % 12 + 1);
  }

  int get daysInMonth => DateTime.utc(year, month + 1, 0).day;

  CalendarDate dayOf(int day) => CalendarDate(year, month, day);

  @override
  int compareTo(YearMonth other) => index.compareTo(other.index);

  bool operator <(YearMonth other) => index < other.index;
  bool operator >(YearMonth other) => index > other.index;
  bool operator <=(YearMonth other) => index <= other.index;
  bool operator >=(YearMonth other) => index >= other.index;

  @override
  List<Object?> get props => [year, month];

  @override
  String toString() => 'YearMonth($year-$month)';
}

/// День недели даты с понедельника: 0 — понедельник, 6 — воскресенье.
int weekdayIndex(CalendarDate date) =>
    DateTime.utc(date.year, date.month, date.day).weekday - 1;

/// Сетка месяца: недели по семь ячеек от понедельника до воскресенья; число — день месяца, `null` — пустая ячейка до первого и после
/// последнего дня. Строк столько, сколько недель касается месяц (от четырёх до шести).
List<List<int?>> monthGrid(YearMonth m) {
  final lead = weekdayIndex(m.dayOf(1));
  final cells = <int?>[
    for (var i = 0; i < lead; i++) null,
    for (var d = 1; d <= m.daysInMonth; d++) d,
  ];
  while (cells.length % 7 != 0) {
    cells.add(null);
  }
  return [for (var i = 0; i < cells.length; i += 7) cells.sublist(i, i + 7)];
}

const List<String> weekdayShort = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];

const List<String> _weekdayLong = [
  'понедельник',
  'вторник',
  'среда',
  'четверг',
  'пятница',
  'суббота',
  'воскресенье',
];

/// «понедельник» для даты.
String weekdayName(CalendarDate date) => _weekdayLong[weekdayIndex(date)];

/// «Декабрь 2026»: название месяца с большой буквы и год.
String monthTitle(YearMonth m) {
  final name = monthNominative(m.month);
  return '${name[0].toUpperCase()}${name.substring(1)} ${m.year}';
}
