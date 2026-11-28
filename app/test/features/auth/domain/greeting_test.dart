import 'package:app/features/auth/domain/greeting.dart';
import 'package:flutter_test/flutter_test.dart';

// Приветствие по времени суток: границы по ЛОКАЛЬНОМУ времени, начало включительно; тексты; время только из часов приложения.
// Границы и тексты написаны здесь отдельно от кода. Имена выдуманные.

DateTime at(int hour, [int minute = 0]) => DateTime(2026, 11, 18, hour, minute);

void main() {
  group('границы частей суток (начало включительно)', () {
    final table = <(int, int, DayPart)>[
      (0, 0, DayPart.night),
      (1, 30, DayPart.night),
      (4, 59, DayPart.night),
      (5, 0, DayPart.morning),
      (8, 15, DayPart.morning),
      (11, 59, DayPart.morning),
      (12, 0, DayPart.day),
      (15, 0, DayPart.day),
      (17, 59, DayPart.day),
      (18, 0, DayPart.evening),
      (20, 30, DayPart.evening),
      (22, 59, DayPart.evening),
      (23, 0, DayPart.night),
      (23, 59, DayPart.night),
    ];
    for (final (h, m, part) in table) {
      test(
        '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')} — $part',
        () {
          expect(dayPartAt(at(h, m)), part);
        },
      );
    }

    test('каждая из 24 × 60 минут относится ровно к одной части и совпадает с таблицей часов', () {
      const expectedByHour = [
        ...[
          DayPart.night,
          DayPart.night,
          DayPart.night,
          DayPart.night,
          DayPart.night,
        ], // 0–4
        ...[
          DayPart.morning,
          DayPart.morning,
          DayPart.morning,
          DayPart.morning,
          DayPart.morning,
          DayPart.morning,
          DayPart.morning,
        ], // 5–11
        ...[
          DayPart.day,
          DayPart.day,
          DayPart.day,
          DayPart.day,
          DayPart.day,
          DayPart.day,
        ], // 12–17
        ...[
          DayPart.evening,
          DayPart.evening,
          DayPart.evening,
          DayPart.evening,
          DayPart.evening,
        ], // 18–22
        DayPart.night, // 23
      ];
      expect(expectedByHour, hasLength(24));
      for (var h = 0; h < 24; h++) {
        for (var m = 0; m < 60; m++) {
          expect(dayPartAt(at(h, m)), expectedByHour[h], reason: '$h:$m');
        }
      }
    });

    test('секунды и миллисекунды границу не сдвигают', () {
      expect(dayPartAt(DateTime(2026, 11, 18, 4, 59, 59, 999)), DayPart.night);
      expect(dayPartAt(DateTime(2026, 11, 18, 5, 0, 0, 0)), DayPart.morning);
      expect(
        dayPartAt(DateTime(2026, 11, 18, 22, 59, 59, 999)),
        DayPart.evening,
      );
      expect(dayPartAt(DateTime(2026, 11, 18, 23, 0, 0, 0)), DayPart.night);
    });

    test('дата значения не имеет: тот же час в другой день и год', () {
      expect(dayPartAt(DateTime(2027, 2, 28, 12, 0)), DayPart.day);
      expect(dayPartAt(DateTime(2024, 2, 29, 4, 59)), DayPart.night);
    });
  });

  group('тексты', () {
    test('без имени только фраза', () {
      expect(greetingText(DayPart.morning, null), 'Доброе утро');
      expect(greetingText(DayPart.day, null), 'Добрый день');
      expect(greetingText(DayPart.evening, null), 'Добрый вечер');
      expect(greetingText(DayPart.night, null), 'Доброй ночи');
    });

    test('с именем: запятая и пробел', () {
      expect(greetingText(DayPart.morning, 'Алексей'), 'Доброе утро, Алексей');
      expect(greetingText(DayPart.day, 'Алексей'), 'Добрый день, Алексей');
      expect(greetingText(DayPart.evening, 'Алексей'), 'Добрый вечер, Алексей');
      expect(greetingText(DayPart.night, 'Алексей'), 'Доброй ночи, Алексей');
    });

    test('пустое имя и имя из пробелов — как без имени', () {
      expect(greetingText(DayPart.day, ''), 'Добрый день');
      expect(greetingText(DayPart.day, '   '), 'Добрый день');
    });

    test('имя с пробелами по краям не даёт двойных пробелов', () {
      expect(greetingText(DayPart.day, ' Алексей '), 'Добрый день, Алексей');
    });

    test('составное имя остаётся как есть', () {
      expect(
        greetingText(DayPart.evening, 'Анна-Мария'),
        'Добрый вечер, Анна-Мария',
      );
      expect(greetingText(DayPart.evening, "О'Нил"), "Добрый вечер, О'Нил");
    });
  });

  group('время только из часов приложения', () {
    test('dayPartOf читает переданные часы', () {
      expect(dayPartOf(() => at(6)), DayPart.morning);
      expect(dayPartOf(() => at(13)), DayPart.day);
      expect(dayPartOf(() => at(19)), DayPart.evening);
      expect(dayPartOf(() => at(2)), DayPart.night);
    });

    test('greetingNow: часы и имя вместе', () {
      expect(greetingNow(() => at(9), 'Алексей'), 'Доброе утро, Алексей');
      expect(greetingNow(() => at(9), null), 'Доброе утро');
    });

    test('часы читаются в момент вызова, а не при создании', () {
      var hour = 6;
      DateTime clock() => at(hour);
      expect(dayPartOf(clock), DayPart.morning);
      hour = 13;
      expect(dayPartOf(clock), DayPart.day);
    });

    test('момент в UTC переводится в местное время телефона, а не берётся как есть', () {
      // 24 момента UTC: ожидаемый час считается вручную по смещению зоны этой машины, без обращения к `.hour` местного значения
      for (var h = 0; h < 24; h++) {
        final utc = DateTime.utc(2026, 7, 1, h, 30);
        final offset = utc.toLocal().timeZoneOffset;
        final shifted = DateTime.utc(2026, 7, 1, h, 30).add(offset);
        final expected = dayPartAt(
          DateTime(2026, 7, 1, shifted.hour, shifted.minute),
        );
        expect(
          dayPartOf(() => utc),
          expected,
          reason: 'UTC $h:30, смещение $offset',
        );
      }
    });

    test('один и тот же момент даёт разные части суток при разных смещениях (расчётом по смещению)', () {
      final utc = DateTime.utc(2026, 7, 1, 20, 0);
      // жители UTC+0, UTC+3 и UTC+5:30 видят на часах 20:00, 23:00 и 01:30
      DateTime view(Duration offset) {
        final l = utc.add(offset);
        return DateTime(l.year, l.month, l.day, l.hour, l.minute);
      }

      expect(dayPartAt(view(Duration.zero)), DayPart.evening);
      expect(dayPartAt(view(const Duration(hours: 3))), DayPart.night);
      expect(
        dayPartAt(view(const Duration(hours: 5, minutes: 30))),
        DayPart.night,
      );
      expect(dayPartAt(view(const Duration(hours: -8))), DayPart.day);
    });
  });
}
