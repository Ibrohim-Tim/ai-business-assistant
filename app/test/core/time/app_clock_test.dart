import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:flutter_test/flutter_test.dart';

// «Сегодня» по Москве: UTC+3 круглый год, не зависит от часового пояса телефона. Ожидания записаны датами, а не
// вычислены тем же кодом.

void main() {
  group('moscowDateOf: граница суток по Москве', () {
    test('21:00 UTC — уже полночь по Москве: дата следующего дня', () {
      expect(
        moscowDateOf(DateTime.utc(2026, 9, 29, 21, 0, 0)),
        CalendarDate(2026, 9, 30),
      );
    });

    test('20:59:59 UTC — ещё прежняя дата', () {
      expect(
        moscowDateOf(DateTime.utc(2026, 9, 29, 20, 59, 59)),
        CalendarDate(2026, 9, 29),
      );
    });

    test('00:00 UTC — по Москве уже 03:00 того же дня', () {
      expect(
        moscowDateOf(DateTime.utc(2026, 9, 29, 0, 0, 0)),
        CalendarDate(2026, 9, 29),
      );
    });

    test('граница месяца и года', () {
      expect(
        moscowDateOf(DateTime.utc(2026, 12, 31, 21, 0)),
        CalendarDate(2027, 1, 1),
      );
      expect(
        moscowDateOf(DateTime.utc(2026, 12, 31, 20, 59, 59)),
        CalendarDate(2026, 12, 31),
      );
      expect(
        moscowDateOf(DateTime.utc(2028, 2, 28, 21, 0)),
        CalendarDate(2028, 2, 29),
      );
    });

    test('летнее время у телефона не влияет: зимой и летом сдвиг один', () {
      expect(
        moscowDateOf(DateTime.utc(2026, 1, 15, 21, 0)),
        CalendarDate(2026, 1, 16),
      );
      expect(
        moscowDateOf(DateTime.utc(2026, 7, 15, 21, 0)),
        CalendarDate(2026, 7, 16),
      );
    });

    test('любой момент, переданный в локальном поясе, даёт ту же дату, что в UTC (пояс телефона не влияет)', () {
      final cases = <(DateTime, CalendarDate)>[
        (
          DateTime.utc(2026, 9, 29, 19, 0),
          CalendarDate(2026, 9, 29),
        ), // 22:00 по Москве
        (
          DateTime.utc(2026, 9, 29, 20, 59, 59),
          CalendarDate(2026, 9, 29),
        ), // 23:59:59
        (DateTime.utc(2026, 9, 29, 21, 0), CalendarDate(2026, 9, 30)), // 00:00
        (DateTime.utc(2026, 9, 29, 2, 0), CalendarDate(2026, 9, 29)), // 05:00
        (DateTime.utc(2026, 1, 1, 0, 30), CalendarDate(2026, 1, 1)),
        (DateTime.utc(2026, 12, 31, 22, 0), CalendarDate(2027, 1, 1)),
      ];
      for (final (moment, expected) in cases) {
        expect(moscowDateOf(moment), expected, reason: '$moment UTC');
        expect(
          moscowDateOf(moment.toLocal()),
          expected,
          reason: '$moment в локальном поясе',
        );
      }
    });

    test(
      'момент в локальном поясе даёт ту же дату, что и тот же момент в UTC',
      () {
        final moment = DateTime.utc(2026, 9, 29, 21, 30);
        expect(moscowDateOf(moment.toLocal()), moscowDateOf(moment));
        expect(moscowDateOf(moment.toLocal()), CalendarDate(2026, 9, 30));
      },
    );
  });

  group('AppClock', () {
    test('moscowToday берёт время у переданных часов', () {
      final clock = AppClock(() => DateTime.utc(2026, 11, 16, 22, 0));
      expect(clock.moscowToday(), CalendarDate(2026, 11, 17));
    });

    test('каждый вызов читает часы заново', () {
      var now = DateTime.utc(2026, 11, 16, 12);
      final clock = AppClock(() => now);
      expect(clock.moscowToday(), CalendarDate(2026, 11, 16));
      now = DateTime.utc(2026, 11, 16, 21);
      expect(clock.moscowToday(), CalendarDate(2026, 11, 17));
    });

    test('системные часы возвращают текущий момент', () {
      final before = DateTime.now().toUtc();
      final got = const AppClock.system().now().toUtc();
      final after = DateTime.now().toUtc();
      expect(got.isBefore(before), isFalse);
      expect(got.isAfter(after), isFalse);
    });
  });
}
