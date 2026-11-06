import 'package:app/core/format/calendar_date.dart';
import 'package:flutter_test/flutter_test.dart';

final nbsp = String.fromCharCode(0xA0);

CalendarDate d(String s) => CalendarDate.tryParse(s)!;

void main() {
  group('разбор', () {
    test('компоненты строки', () {
      final date = d('2026-09-29');
      expect([date.year, date.month, date.day], [2026, 9, 29]);
    });

    test('границы суток, месяца и года остаются теми же числами', () {
      expect(d('2026-09-30').day, 30);
      expect(d('2026-12-31').month, 12);
      expect(d('2026-12-31').day, 31);
      expect(d('2027-01-01').year, 2027);
      expect(d('2027-01-01').day, 1);
      expect(d('2026-03-01').day, 1);
    });

    test('29 февраля: только в високосные годы', () {
      expect(CalendarDate.tryParse('2024-02-29'), isNotNull);
      expect(CalendarDate.tryParse('2000-02-29'), isNotNull);
      expect(CalendarDate.tryParse('2026-02-29'), isNull);
      expect(CalendarDate.tryParse('1900-02-29'), isNull);
      expect(CalendarDate.tryParse('2100-02-29'), isNull);
    });

    test('последний день каждого месяца', () {
      const last = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
      for (var month = 1; month <= 12; month++) {
        final mm = month.toString().padLeft(2, '0');
        expect(
          CalendarDate.tryParse('2026-$mm-${last[month - 1]}'),
          isNotNull,
          reason: 'месяц $month',
        );
        expect(
          CalendarDate.tryParse('2026-$mm-${last[month - 1] + 1}'),
          isNull,
          reason: 'месяц $month, день после последнего',
        );
      }
    });

    test('всё, что не строго YYYY-MM-DD существующей даты, отвергается', () {
      for (final bad in [
        '',
        '2026-9-29',
        '2026-09-9',
        '26-09-29',
        '20260929',
        '2026/09/29',
        '2026-13-01',
        '2026-00-10',
        '2026-09-00',
        '2026-09-31',
        '0000-01-01',
        ' 2026-09-29',
        '2026-09-29 ',
        '2026-09-29\n',
        '2026-09-29T00:00:00Z',
        '2026-09-29T21:00:00+03:00',
        '2026-09-29+03:00',
        '٢٠٢٦-٠٩-٢٩', // арабско-индийские цифры
        '２０２６-０９-２９', // полноширинные цифры
        'не дата',
      ]) {
        expect(CalendarDate.tryParse(bad), isNull, reason: 'строка "$bad"');
      }
    });

    test('фабрика отвергает несуществующую дату', () {
      expect(() => CalendarDate(2026, 2, 30), throwsArgumentError);
      expect(CalendarDate(2026, 9, 29), d('2026-09-29'));
    });
  });

  group('формат «29 сентября 2026»', () {
    test('все месяцы в родительном падеже', () {
      const names = [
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
      for (var month = 1; month <= 12; month++) {
        final mm = month.toString().padLeft(2, '0');
        expect(
          formatLongDate(d('2026-$mm-05')),
          '5$nbsp${names[month - 1]}${nbsp}2026',
        );
      }
    });

    test('границы суток: число не сдвигается', () {
      expect(formatLongDate(d('2026-09-29')), '29$nbspсентября${nbsp}2026');
      expect(formatLongDate(d('2026-09-30')), '30$nbspсентября${nbsp}2026');
      expect(formatLongDate(d('2026-12-31')), '31$nbspдекабря${nbsp}2026');
      expect(formatLongDate(d('2027-01-01')), '1$nbspянваря${nbsp}2027');
      expect(formatLongDate(d('2024-02-29')), '29$nbspфевраля${nbsp}2024');
    });

    test('части разделены неразрывным пробелом, обычного пробела нет', () {
      final s = formatLongDate(d('2026-09-29'));
      expect(s.contains(' '), isFalse);
      expect(s.codeUnits.where((c) => c == 0xA0).length, 2);
    });

    test('без ведущего нуля у числа', () {
      expect(formatLongDate(d('2026-09-05')), startsWith('5$nbsp'));
    });
  });
}
