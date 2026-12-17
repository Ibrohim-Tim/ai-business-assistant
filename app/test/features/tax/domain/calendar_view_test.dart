import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/format/month_grid.dart';
import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/settings/data/reminder_prefs.dart';
import 'package:app/features/tax/data/tax_models.dart';
import 'package:app/features/tax/domain/calendar_view.dart';
import 'package:flutter_test/flutter_test.dart';

// Чистая логика календаря сроков: границы листания, выбранная дата при открытии, точки по видам суммы, состояние напоминания.

const nb = '\u{A0}';

CalendarDate d(int y, int m, int day) => CalendarDate(y, m, day);

TaxCalendarItem item(
  CalendarDate due,
  TaxAmountTag tag, {
  String title = 'Срок',
}) => TaxCalendarItem.fromJson({
  'title': title,
  'due_date':
      '${due.year}-${due.month.toString().padLeft(2, '0')}-${due.day.toString().padLeft(2, '0')}',
  'kind': tag == TaxAmountTag.unknown ? 'report' : 'payment',
  'amount_kopecks': tag == TaxAmountTag.unknown ? null : 100,
  'amount_tag': tag.name,
  'days_until_due': 0,
});

void main() {
  group('границы листания', () {
    final asOf = d(2026, 12, 14);

    test('назад на один месяц, вперёд до месяца последнего срока', () {
      final r = calendarMonthRange(
        asOf: asOf,
        dueDates: [d(2026, 12, 25), d(2027, 4, 28)],
      );
      expect(r.min, const YearMonth(2026, 11));
      expect(r.max, const YearMonth(2027, 4));
    });

    test('не дальше шести месяцев вперёд от месяца даты данных', () {
      final r = calendarMonthRange(asOf: asOf, dueDates: [d(2027, 9, 1)]);
      expect(r.max, const YearMonth(2027, 6));
      // ровно шесть месяцев вперёд: июнь 2027, срок в июне виден
      expect(
        calendarMonthRange(asOf: asOf, dueDates: [d(2027, 6, 30)]).max,
        const YearMonth(2027, 6),
      );
      // июль 2027 уже седьмой месяц
      expect(
        calendarMonthRange(asOf: asOf, dueDates: [d(2027, 7, 1)]).max,
        const YearMonth(2027, 6),
      );
    });

    test(
      'сроков нет или все раньше: только месяц даты данных и один назад',
      () {
        expect(
          calendarMonthRange(asOf: asOf, dueDates: const []).max,
          const YearMonth(2026, 12),
        );
        expect(
          calendarMonthRange(asOf: asOf, dueDates: [d(2026, 10, 1)]).max,
          const YearMonth(2026, 12),
          reason: 'прошедший срок вперёд не сдвигает',
        );
      },
    );

    test('граница на январе: минимум декабрь прошлого года', () {
      final r = calendarMonthRange(
        asOf: d(2027, 1, 5),
        dueDates: [d(2027, 1, 28)],
      );
      expect(r.min, const YearMonth(2026, 12));
      expect(r.max, const YearMonth(2027, 1));
    });

    test('contains и clamp', () {
      final r = calendarMonthRange(asOf: asOf, dueDates: [d(2027, 2, 1)]);
      expect(r.contains(const YearMonth(2026, 11)), isTrue);
      expect(r.contains(const YearMonth(2027, 2)), isTrue);
      expect(r.contains(const YearMonth(2026, 10)), isFalse);
      expect(r.contains(const YearMonth(2027, 3)), isFalse);
      expect(r.clamp(const YearMonth(2026, 1)), const YearMonth(2026, 11));
      expect(r.clamp(const YearMonth(2030, 1)), const YearMonth(2027, 2));
      expect(r.clamp(const YearMonth(2026, 12)), const YearMonth(2026, 12));
    });
  });

  group('что выбрано при открытии', () {
    test(
      'ближайший срок не раньше сегодняшнего дня; срок сегодня подходит',
      () {
        final dates = [d(2026, 12, 28), d(2026, 12, 14), d(2026, 12, 25)];
        expect(
          defaultSelectedDate(today: d(2026, 12, 14), dueDates: dates),
          d(2026, 12, 14),
        );
        expect(
          defaultSelectedDate(today: d(2026, 12, 15), dueDates: dates),
          d(2026, 12, 25),
        );
        expect(
          defaultSelectedDate(today: d(2026, 12, 26), dueDates: dates),
          d(2026, 12, 28),
        );
      },
    );

    test('сроков впереди нет: ничего не выбрано', () {
      expect(
        defaultSelectedDate(
          today: d(2026, 12, 29),
          dueDates: [d(2026, 12, 28)],
        ),
        isNull,
      );
      expect(
        defaultSelectedDate(today: d(2026, 12, 1), dueDates: const []),
        isNull,
      );
    });

    test('сравнение идёт по хронологии через границу года', () {
      expect(
        defaultSelectedDate(
          today: d(2026, 12, 30),
          dueDates: [d(2027, 1, 5), d(2026, 1, 9)],
        ),
        d(2027, 1, 5),
      );
    });

    test('месяц при открытии: месяц выбранной даты, иначе сегодняшний, внутри границ', () {
      final r = calendarMonthRange(
        asOf: d(2026, 12, 14),
        dueDates: [d(2027, 2, 1)],
      );
      expect(
        initialMonth(
          months: r,
          today: d(2026, 12, 14),
          selected: d(2027, 2, 1),
        ),
        const YearMonth(2027, 2),
      );
      expect(
        initialMonth(months: r, today: d(2026, 12, 14), selected: null),
        const YearMonth(2026, 12),
      );
      expect(
        initialMonth(months: r, today: d(2025, 1, 1), selected: null),
        const YearMonth(2026, 11),
        reason: 'вне границ подтягивается к ним',
      );
    });
  });

  group('точки', () {
    test('вид точки по тегу суммы', () {
      expect(dotKindOf(TaxAmountTag.known), DotKind.known);
      expect(dotKindOf(TaxAmountTag.estimate), DotKind.estimate);
      expect(dotKindOf(TaxAmountTag.unknown), DotKind.unknown);
    });

    test(
      'по одной точке на каждый вид, в порядке «известна, оценка, без суммы»',
      () {
        final day = d(2026, 12, 25);
        expect(dotsOf([item(day, TaxAmountTag.unknown)]), [DotKind.unknown]);
        expect(
          dotsOf([
            item(day, TaxAmountTag.unknown),
            item(day, TaxAmountTag.known),
            item(day, TaxAmountTag.known),
          ]),
          [DotKind.known, DotKind.unknown],
        );
        expect(
          dotsOf([
            item(day, TaxAmountTag.estimate),
            item(day, TaxAmountTag.unknown),
            item(day, TaxAmountTag.known),
          ]),
          DotKind.values,
        );
        expect(dotsOf(const []), isEmpty);
      },
    );

    test('сроки группируются по дате', () {
      final a = item(d(2026, 12, 25), TaxAmountTag.known, title: 'А');
      final b = item(d(2026, 12, 25), TaxAmountTag.estimate, title: 'Б');
      final c = item(d(2026, 12, 28), TaxAmountTag.unknown, title: 'В');
      final by = itemsByDate([a, b, c]);
      expect(by.keys, hasLength(2));
      expect(by[d(2026, 12, 25)], [a, b]);
      expect(by[d(2026, 12, 28)], [c]);
      expect(itemsByDate(const []), isEmpty);
    });
  });

  group('напоминание срока', () {
    test('без личной настройки следует общему выбору', () {
      final off = effectiveReminder(
        personal: null,
        general: ReminderChoice.off,
      );
      expect(off.on, isFalse);
      expect(off.personal, isFalse);
      final three = effectiveReminder(
        personal: null,
        general: ReminderChoice.threeDays,
      );
      expect(three.on, isTrue);
      expect(three.days, 3);
      expect(three.personal, isFalse);
      expect(
        effectiveReminder(
          personal: null,
          general: ReminderChoice.sevenDays,
        ).days,
        7,
      );
    });

    test('личное «включено» главнее выключенного общего', () {
      final r = effectiveReminder(
        personal: const PersonalReminder.on(1),
        general: ReminderChoice.off,
      );
      expect(r.on, isTrue);
      expect(r.days, 1);
      expect(r.personal, isTrue);
    });

    test('личное «выключено» главнее включённого общего', () {
      final r = effectiveReminder(
        personal: const PersonalReminder.off(),
        general: ReminderChoice.threeDays,
      );
      expect(r.on, isFalse);
      expect(r.personal, isTrue);
    });

    test('«в день срока» это личное включено с нулём дней', () {
      final r = effectiveReminder(
        personal: const PersonalReminder.on(0),
        general: ReminderChoice.off,
      );
      expect(r.on, isTrue);
      expect(r.days, 0);
    });

    test('при включении переключателя дни берутся из общего, иначе три', () {
      expect(personalDaysFor(ReminderChoice.oneDay), 1);
      expect(personalDaysFor(ReminderChoice.threeDays), 3);
      expect(personalDaysFor(ReminderChoice.sevenDays), 3);
      expect(personalDaysFor(ReminderChoice.off), 3);
    });
  });

  group('выбранная дата для показанного месяца', () {
    final today = d(2026, 12, 14);
    CalendarDate? pick(
      YearMonth month,
      List<CalendarDate> dues, {
      CalendarDate? current,
    }) => selectedForMonth(
      month: month,
      today: today,
      dueDates: dues,
      current: current,
    );

    test('в текущем месяце: срок на сегодня важнее ближайшего будущего', () {
      expect(
        pick(const YearMonth(2026, 12), [
          d(2026, 12, 20),
          d(2026, 12, 14),
          d(2026, 12, 5),
        ]),
        d(2026, 12, 14),
      );
    });

    test('в текущем месяце: на сегодня срока нет — ближайший будущий, а не прошедший', () {
      expect(
        pick(const YearMonth(2026, 12), [
          d(2026, 12, 25),
          d(2026, 12, 28),
          d(2026, 12, 3),
        ]),
        d(2026, 12, 25),
      );
    });

    test('в текущем месяце: будущих сроков нет — последний прошедший', () {
      expect(
        pick(const YearMonth(2026, 12), [
          d(2026, 12, 3),
          d(2026, 12, 9),
          d(2027, 1, 20),
        ]),
        d(2026, 12, 9),
      );
    });

    test('в будущем месяце: его первый срок', () {
      expect(
        pick(const YearMonth(2027, 3), [
          d(2027, 3, 28),
          d(2027, 3, 25),
          d(2027, 4, 1),
        ]),
        d(2027, 3, 25),
      );
    });

    test('в прошлом месяце: его последний срок (ближайший к сегодня)', () {
      expect(
        pick(const YearMonth(2026, 11), [
          d(2026, 11, 5),
          d(2026, 11, 25),
          d(2026, 12, 25),
        ]),
        d(2026, 11, 25),
      );
    });

    test('сроков в месяце нет — выбора нет, даже если они есть в соседних', () {
      expect(
        pick(const YearMonth(2027, 1), [d(2026, 12, 25), d(2027, 3, 25)]),
        isNull,
      );
      expect(pick(const YearMonth(2027, 1), const []), isNull);
    });

    test('текущий выбор остаётся, пока срок на неё есть в этом месяце; иначе ближайший', () {
      final dues = [d(2026, 12, 25), d(2026, 12, 28)];
      expect(
        pick(const YearMonth(2026, 12), dues, current: d(2026, 12, 28)),
        d(2026, 12, 28),
      );
      expect(
        pick(const YearMonth(2026, 12), dues, current: d(2026, 12, 11)),
        d(2026, 12, 25),
        reason: 'на 11-е срока нет',
      );
      expect(
        pick(const YearMonth(2026, 12), dues, current: d(2027, 1, 15)),
        d(2026, 12, 25),
        reason: 'выбор из другого месяца',
      );
    });

    test('граница года и дубли дат', () {
      expect(
        pick(const YearMonth(2027, 1), [
          d(2027, 1, 12),
          d(2027, 1, 12),
          d(2026, 12, 31),
        ]),
        d(2027, 1, 12),
      );
      expect(
        pick(const YearMonth(2026, 12), [d(2026, 12, 31), d(2026, 12, 31)]),
        d(2026, 12, 31),
      );
    });
  });

  group('тексты напоминания', () {
    test('когда придёт: дата срока минус дни, в 10:00', () {
      expect(
        reminderWhen(3, d(2026, 12, 28)),
        'за 3 дня, 25$nbдекабря в 10:00',
      );
      expect(
        reminderWhen(1, d(2026, 12, 28)),
        'за 1 день, 27$nbдекабря в 10:00',
      );
      expect(
        reminderWhen(0, d(2026, 12, 28)),
        'в день срока, 28$nbдекабря в 10:00',
      );
      expect(
        reminderWhen(7, d(2026, 12, 28)),
        'за 7 дней, 21$nbдекабря в 10:00',
      );
    });

    test('через границу месяца и года', () {
      expect(reminderWhen(3, d(2027, 1, 2)), 'за 3 дня, 30$nbдекабря в 10:00');
      expect(reminderWhen(1, d(2026, 3, 1)), 'за 1 день, 28$nbфевраля в 10:00');
    });

    test('подписи вариантов выбора', () {
      expect(reminderChoiceLabel(1), 'За 1 день');
      expect(reminderChoiceLabel(3), 'За 3 дня');
      expect(reminderChoiceLabel(0), 'В день срока');
    });

    test('короткая дата списка', () {
      expect(shortDate(d(2026, 12, 25)), '25 дек');
      expect(shortDate(d(2027, 5, 1)), '1 мая');
      expect(shortDate(d(2027, 1, 9)), '9 янв');
    });
  });
}
