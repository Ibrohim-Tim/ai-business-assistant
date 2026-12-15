import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/format/month_grid.dart';
import 'package:flutter_test/flutter_test.dart';

// Сетка месяца: недели с понедельника, пустые ячейки до первого и после последнего дня, граничные месяцы и сдвиг через границу года.

int daysIn(List<List<int?>> g) => g.expand((w) => w).whereType<int>().length;

void main() {
  group('число дней месяца', () {
    test('28, 29, 30 и 31 день', () {
      expect(const YearMonth(2027, 2).daysInMonth, 28);
      expect(const YearMonth(2028, 2).daysInMonth, 29); // високосный
      expect(const YearMonth(2100, 2).daysInMonth, 28); // кратен 100, не 400
      expect(const YearMonth(2000, 2).daysInMonth, 29); // кратен 400
      expect(const YearMonth(2026, 4).daysInMonth, 30);
      expect(const YearMonth(2026, 12).daysInMonth, 31);
    });
  });

  group('день недели с понедельника', () {
    test('известные даты', () {
      expect(weekdayIndex(CalendarDate(2026, 12, 1)), 1); // вторник
      expect(weekdayIndex(CalendarDate(2026, 12, 14)), 0); // понедельник
      expect(weekdayIndex(CalendarDate(2026, 12, 6)), 6); // воскресенье
      expect(weekdayName(CalendarDate(2026, 12, 28)), 'понедельник');
      expect(weekdayName(CalendarDate(2026, 12, 31)), 'четверг');
    });
  });

  group('сетка', () {
    test('декабрь 2026: начинается во вторник, пять недель, как на макете', () {
      final g = monthGrid(const YearMonth(2026, 12));
      expect(g, hasLength(5));
      expect(g.first, [null, 1, 2, 3, 4, 5, 6]);
      expect(g[3], [21, 22, 23, 24, 25, 26, 27]);
      expect(g.last, [28, 29, 30, 31, null, null, null]);
      expect(daysIn(g), 31);
    });

    test('месяц, начинающийся в понедельник и кончающийся в воскресенье: без пустых ячеек', () {
      // февраль 2027: 1-е понедельник, 28 дней, четыре полные недели
      final g = monthGrid(const YearMonth(2027, 2));
      expect(g, hasLength(4));
      expect(g.expand((w) => w).contains(null), isFalse);
      expect(g.first.first, 1);
      expect(g.last.last, 28);
    });

    test('месяц на шести неделях', () {
      // август 2026: 1-е суббота, 31 день: 6 недель
      final g = monthGrid(const YearMonth(2026, 8));
      expect(g, hasLength(6));
      expect(g.first, [null, null, null, null, null, 1, 2]);
      expect(g.last, [31, null, null, null, null, null, null]);
    });

    test('каждая строка из семи ячеек, дни идут подряд, число дней равно длине месяца', () {
      for (var y = 2024; y <= 2030; y++) {
        for (var m = 1; m <= 12; m++) {
          final ym = YearMonth(y, m);
          final g = monthGrid(ym);
          expect(g.every((w) => w.length == 7), isTrue, reason: '$ym');
          expect(daysIn(g), ym.daysInMonth, reason: '$ym');
          final days = g.expand((w) => w).whereType<int>().toList();
          expect(days, [for (var d = 1; d <= ym.daysInMonth; d++) d]);
          // первый день стоит в столбце своего дня недели
          expect(g.first.indexOf(1), weekdayIndex(ym.dayOf(1)), reason: '$ym');
          expect(g.length, inInclusiveRange(4, 6));
        }
      }
    });

    test('февраль 2028 (29 дней) и февраль 2027 (28 дней)', () {
      expect(daysIn(monthGrid(const YearMonth(2028, 2))), 29);
      expect(daysIn(monthGrid(const YearMonth(2027, 2))), 28);
    });
  });

  group('сдвиг месяцев', () {
    test(
      'декабрь + 1 = январь следующего года, январь - 1 = декабрь прошлого',
      () {
        expect(
          const YearMonth(2026, 12).addMonths(1),
          const YearMonth(2027, 1),
        );
        expect(
          const YearMonth(2027, 1).addMonths(-1),
          const YearMonth(2026, 12),
        );
        expect(
          const YearMonth(2026, 12).addMonths(0),
          const YearMonth(2026, 12),
        );
        expect(
          const YearMonth(2026, 6).addMonths(6),
          const YearMonth(2026, 12),
        );
        expect(const YearMonth(2026, 7).addMonths(6), const YearMonth(2027, 1));
        expect(
          const YearMonth(2026, 1).addMonths(-13),
          const YearMonth(2024, 12),
        );
        expect(
          const YearMonth(2026, 12).addMonths(24),
          const YearMonth(2028, 12),
        );
      },
    );

    test('сравнение месяцев по хронологии, не по номеру месяца', () {
      expect(const YearMonth(2027, 1) > const YearMonth(2026, 12), isTrue);
      expect(const YearMonth(2026, 12) < const YearMonth(2027, 1), isTrue);
      expect(const YearMonth(2026, 12) <= const YearMonth(2026, 12), isTrue);
      expect(const YearMonth(2026, 12) >= const YearMonth(2026, 12), isTrue);
      expect(
        const YearMonth(2026, 12).compareTo(const YearMonth(2026, 11)),
        greaterThan(0),
      );
      expect(
        YearMonth.of(CalendarDate(2026, 12, 15)),
        const YearMonth(2026, 12),
      );
    });
  });

  group('подписи', () {
    test('заголовок месяца и дни недели', () {
      expect(monthTitle(const YearMonth(2026, 12)), 'Декабрь 2026');
      expect(monthTitle(const YearMonth(2027, 3)), 'Март 2027');
      expect(weekdayShort, ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс']);
    });
  });
}
