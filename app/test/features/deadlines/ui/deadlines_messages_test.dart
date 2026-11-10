import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/deadlines/ui/deadlines_messages.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/deadlines_fixture.dart';

void main() {
  group('«через N дней»', () {
    final nb = String.fromCharCode(0xA0);
    final expected = <int, String>{
      0: 'сегодня',
      1: 'через 1 день',
      2: 'через 2 дня',
      4: 'через 4 дня',
      5: 'через 5 дней',
      7: 'через 7 дней',
      10: 'через 10 дней',
      11: 'через 11 дней',
      12: 'через 12 дней',
      14: 'через 14 дней',
      20: 'через 20 дней',
      21: 'через 21 день',
      22: 'через 22 дня',
      25: 'через 25 дней',
      27: 'через 27 дней',
      101: 'через 101 день',
      111: 'через 111 дней',
      112: 'через 112 дней',
      122: 'через 122 дня',
      365: 'через 365 дней',
    };
    expected.forEach((days, text) {
      test('$days', () => expect(daysUntilText(days), text));
    });
    test('обычные пробелы, а не неразрывные (строка может переноситься)', () {
      expect(daysUntilText(7).contains(nb), isFalse);
    });
  });

  group('дата срока', () {
    test('год не показывается, если он тот же, что у даты данных', () {
      final item = deadline(dueDate: CalendarDate(2026, 10, 6));
      expect(
        deadlineDateText(item, CalendarDate(2026, 9, 29)),
        '6\u{A0}октября',
      );
    });

    test('год показывается, если срок в следующем году', () {
      final item = deadline(dueDate: CalendarDate(2027, 1, 15));
      expect(
        deadlineDateText(item, CalendarDate(2026, 12, 20)),
        '15\u{A0}января\u{A0}2027',
      );
    });

    test('год показывается и тогда, когда даты данных нет (сверить нечем)', () {
      final item = deadline(dueDate: CalendarDate(2026, 10, 6));
      expect(deadlineDateText(item, null), '6\u{A0}октября\u{A0}2026');
    });

    test('день без нуля и месяц в родительном падеже', () {
      expect(formatDayMonth(CalendarDate(2026, 3, 5)), '5\u{A0}марта');
      expect(formatDayMonth(CalendarDate(2026, 12, 31)), '31\u{A0}декабря');
    });
  });

  test('строки макета', () {
    expect(deadlinesTitle, 'Сроки');
    expect(deadlinesSubtitle, 'Ближайшие сроки из вашего списка');
    expect(nearestLabel, 'Ближайший');
    expect(unknownAmountText, 'Сумма пока неизвестна.');
  });
}
