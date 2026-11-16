import 'package:app/core/time/app_clock.dart';

/// «Сейчас» в тестах: 30 сентября 2026, 12:00 по Москве. Это на сутки позже даты данных фикстур (29 сентября 2026), поэтому
/// данные фикстур свежие и плашки «Данные могли устареть» нет; устаревание проверяют тесты со своими часами.
final DateTime testNow = DateTime.utc(2026, 9, 30, 9);

final AppClock testClock = AppClock(() => testNow);

/// Часы на [days] суток позже даты данных фикстур (29 сентября 2026), полдень по Москве.
AppClock clockDaysAfterFixtureData(int days) =>
    AppClock(() => DateTime.utc(2026, 9, 29, 9).add(Duration(days: days)));
