import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/time/data_staleness.dart';
import 'package:flutter_test/flutter_test.dart';

// Граница «данные устарели»: старше трёх суток. Число 3 записано здесь отдельно от кода.

void main() {
  final asOf = CalendarDate(2026, 9, 29);

  test('порог записан: три суток', () {
    expect(staleDataAfterDays, 3);
  });

  group('isDataStale: граница в сутках', () {
    test('в тот же день — свежие', () {
      expect(isDataStale(asOf, CalendarDate(2026, 9, 29)), isFalse);
    });

    test('2 суток — свежие', () {
      expect(isDataStale(asOf, CalendarDate(2026, 10, 1)), isFalse);
    });

    test('ровно 3 суток — ещё свежие', () {
      expect(isDataStale(asOf, CalendarDate(2026, 10, 2)), isFalse);
    });

    test('4 суток — устарели', () {
      expect(isDataStale(asOf, CalendarDate(2026, 10, 3)), isTrue);
    });

    test('намного позже — устарели', () {
      expect(isDataStale(asOf, CalendarDate(2026, 11, 16)), isTrue);
    });
  });

  group('isDataStale: особые случаи', () {
    test('даты данных нет — не устарели (и ошибки нет)', () {
      expect(isDataStale(null, CalendarDate(2026, 11, 16)), isFalse);
    });

    test('дата в будущем — не устарели', () {
      expect(
        isDataStale(CalendarDate(2026, 12, 31), CalendarDate(2026, 11, 16)),
        isFalse,
      );
      expect(isDataStale(asOf, CalendarDate(2026, 9, 28)), isFalse);
    });

    test(
      'граница через месяц, год и 29 февраля считается календарными сутками',
      () {
        // 30 сентября → 3 октября: ровно 3 суток; → 4 октября: 4
        expect(
          isDataStale(CalendarDate(2026, 9, 30), CalendarDate(2026, 10, 3)),
          isFalse,
        );
        expect(
          isDataStale(CalendarDate(2026, 9, 30), CalendarDate(2026, 10, 4)),
          isTrue,
        );
        // 30 декабря → 2 января: 3 суток
        expect(
          isDataStale(CalendarDate(2026, 12, 30), CalendarDate(2027, 1, 2)),
          isFalse,
        );
        expect(
          isDataStale(CalendarDate(2026, 12, 30), CalendarDate(2027, 1, 3)),
          isTrue,
        );
        // високосный год: 27 февраля 2028 → 1 марта 2028: 3 суток (есть 29 февраля)
        expect(
          isDataStale(CalendarDate(2028, 2, 27), CalendarDate(2028, 3, 1)),
          isFalse,
        );
        expect(
          isDataStale(CalendarDate(2028, 2, 27), CalendarDate(2028, 3, 2)),
          isTrue,
        );
        // не високосный: 26 февраля 2027 → 1 марта 2027: 3 суток
        expect(
          isDataStale(CalendarDate(2027, 2, 26), CalendarDate(2027, 3, 1)),
          isFalse,
        );
        expect(
          isDataStale(CalendarDate(2027, 2, 26), CalendarDate(2027, 3, 2)),
          isTrue,
        );
      },
    );

    test('переходы на летнее время у других поясов не меняют число суток', () {
      // 27 марта 2027 → 30 марта 2027 (в Европе переход 28 марта): 3 суток
      expect(
        isDataStale(CalendarDate(2027, 3, 27), CalendarDate(2027, 3, 30)),
        isFalse,
      );
      expect(
        isDataStale(CalendarDate(2027, 3, 27), CalendarDate(2027, 3, 31)),
        isTrue,
      );
      // США: начало летнего времени 8 марта 2026 (сутки из 23 часов): 5 → 9 марта 2026 это 4 суток, то есть устарело
      // (сравнение «по часам» дало бы 3 суток 23 часа и «свежее»; ловит, когда тесты идут в поясе с таким переходом)
      expect(
        isDataStale(CalendarDate(2026, 3, 5), CalendarDate(2026, 3, 9)),
        isTrue,
      );
      expect(
        isDataStale(CalendarDate(2026, 3, 5), CalendarDate(2026, 3, 8)),
        isFalse,
      );
      expect(
        isDataStale(CalendarDate(2027, 3, 12), CalendarDate(2027, 3, 16)),
        isTrue,
      );
      expect(
        daysBetween(CalendarDate(2026, 3, 5), CalendarDate(2026, 3, 9)),
        4,
      );
      // 24 октября 2026 → 27 октября 2026 (переход 25 октября): 3 суток
      expect(
        isDataStale(CalendarDate(2026, 10, 24), CalendarDate(2026, 10, 27)),
        isFalse,
      );
      expect(
        isDataStale(CalendarDate(2026, 10, 24), CalendarDate(2026, 10, 28)),
        isTrue,
      );
    });
  });

  group('daysBetween', () {
    test('считает со знаком', () {
      expect(
        daysBetween(CalendarDate(2026, 9, 29), CalendarDate(2026, 10, 2)),
        3,
      );
      expect(
        daysBetween(CalendarDate(2026, 10, 2), CalendarDate(2026, 9, 29)),
        -3,
      );
      expect(daysBetween(asOf, asOf), 0);
    });
  });

  group('oldestDate', () {
    test('самая старая из дат, пустые пропускаются', () {
      expect(
        oldestDate([
          CalendarDate(2026, 10, 1),
          null,
          CalendarDate(2026, 9, 29),
          CalendarDate(2026, 9, 30),
        ]),
        CalendarDate(2026, 9, 29),
      );
      expect(
        oldestDate([CalendarDate(2026, 9, 29), CalendarDate(2027, 1, 1)]),
        CalendarDate(2026, 9, 29),
      );
    });

    test('дат нет — null', () {
      expect(oldestDate(const []), isNull);
      expect(oldestDate([null, null]), isNull);
    });
  });
}
