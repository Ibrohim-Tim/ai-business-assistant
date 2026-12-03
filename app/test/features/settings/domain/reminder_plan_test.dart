import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/deadlines/data/deadlines_models.dart';
import 'package:app/features/settings/domain/reminder_plan.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/deadlines_fixture.dart' show deadline;

// Расписание напоминаний: время показа, границы, лимит, дубли, тексты без сумм.

const String nb = ' ';

/// 10:00 по Москве = 07:00 UTC.
DateTime moscow10(int y, int m, int d) => DateTime.utc(y, m, d, 7);

List<DeadlineItem> one({int? amount = 38000000, CalendarDate? due}) => [
  deadline(amount: amount, dueDate: due ?? CalendarDate(2026, 10, 6)),
];

void main() {
  final now = DateTime.utc(2026, 9, 30, 9);

  test('за 3 дня в 10:00 по Москве', () {
    final plan = planReminders(
      items: one(),
      daysBefore: 3,
      now: now,
      hideAmounts: false,
    );
    expect(plan, hasLength(1));
    expect(
      plan.single.fireAtUtcMs,
      moscow10(2026, 10, 3).millisecondsSinceEpoch,
    );
    expect(plan.single.title, 'Платежи контрагентам');
  });

  test('1, 3 и 7 дней дают свои даты', () {
    final early = DateTime.utc(2026, 9, 1);
    for (final (days, month, day) in [(1, 10, 5), (3, 10, 3), (7, 9, 29)]) {
      final plan = planReminders(
        items: one(),
        daysBefore: days,
        now: early,
        hideAmounts: false,
      );
      expect(
        plan.single.fireAtUtcMs,
        moscow10(2026, month, day).millisecondsSinceEpoch,
        reason: '$days',
      );
    }
  });

  test('переход через границу месяца и года', () {
    final plan = planReminders(
      items: one(due: CalendarDate(2027, 1, 2)),
      daysBefore: 3,
      now: now,
      hideAmounts: false,
    );
    expect(
      plan.single.fireAtUtcMs,
      moscow10(2026, 12, 30).millisecondsSinceEpoch,
    );
  });

  test('прошедшее время и ровно сейчас пропускаются, на миллисекунду позже ставится', () {
    final fire = moscow10(2026, 10, 3);
    List<Object> at(DateTime n) =>
        planReminders(items: one(), daysBefore: 3, now: n, hideAmounts: false);
    expect(at(fire), isEmpty);
    expect(at(fire.add(const Duration(milliseconds: 1))), isEmpty);
    expect(at(fire.subtract(const Duration(milliseconds: 1))), hasLength(1));
  });

  test('срок, до которого осталось меньше N дней, не напоминается', () {
    final plan = planReminders(
      items: one(due: CalendarDate(2026, 10, 1)),
      daysBefore: 7,
      now: now,
      hideAmounts: false,
    );
    expect(plan, isEmpty);
  });

  test('выключено (0 дней) — пусто', () {
    expect(
      planReminders(items: one(), daysBefore: 0, now: now, hideAmounts: false),
      isEmpty,
    );
    expect(
      planReminders(items: one(), daysBefore: -1, now: now, hideAmounts: false),
      isEmpty,
    );
  });

  group('текст', () {
    test('сумма известна: «Срок 6 октября: 380 000 ₽»', () {
      final p = planReminders(
        items: one(),
        daysBefore: 3,
        now: now,
        hideAmounts: false,
      ).single;
      expect(p.body, 'Срок 6$nbоктября: 380${nb}000$nb₽');
    });

    test('сумма неизвестна: только дата', () {
      final p = planReminders(
        items: one(amount: null),
        daysBefore: 3,
        now: now,
        hideAmounts: false,
      ).single;
      expect(p.body, 'Срок 6$nbоктября');
    });

    test('«Скрывать суммы»: сумм нет вообще', () {
      final p = planReminders(
        items: one(),
        daysBefore: 3,
        now: now,
        hideAmounts: true,
      ).single;
      expect(p.body, 'Срок 6$nbоктября');
      expect(p.body, isNot(contains('₽')));
    });

    test(
      'сумма, попавшая в название срока, при скрытии тоже заменяется в тексте',
      () {
        final items = [deadline(title: 'Оплата 50 000 ₽', amount: null)];
        final p = planReminders(
          items: items,
          daysBefore: 3,
          now: now,
          hideAmounts: true,
        ).single;
        expect(
          '${p.title} ${p.body}',
          contains('50 000'),
          reason: 'заголовок — название срока как в списке',
        );
        expect(p.body, isNot(contains('₽')));
      },
    );

    test('в тексте нет советов', () {
      final p = planReminders(
        items: one(),
        daysBefore: 3,
        now: now,
        hideAmounts: false,
      ).single;
      for (final bad in [
        'рекоменд',
        'следует',
        'необходимо',
        'срочно',
        'оплатите',
      ]) {
        expect('${p.title} ${p.body}'.toLowerCase(), isNot(contains(bad)));
      }
    });
  });

  group('набор', () {
    test('порядок по времени показа, затем по идентификатору', () {
      final items = [
        deadline(title: 'Б', dueDate: CalendarDate(2026, 10, 20)),
        deadline(title: 'А', dueDate: CalendarDate(2026, 10, 10)),
        deadline(title: 'В', dueDate: CalendarDate(2026, 10, 10)),
      ];
      final plan = planReminders(
        items: items,
        daysBefore: 3,
        now: now,
        hideAmounts: false,
      );
      expect(
        [for (final p in plan) p.fireAtUtcMs],
        [
          moscow10(2026, 10, 7).millisecondsSinceEpoch,
          moscow10(2026, 10, 7).millisecondsSinceEpoch,
          moscow10(2026, 10, 17).millisecondsSinceEpoch,
        ],
      );
      expect(plan.last.title, 'Б');
      expect(plan[0].id.compareTo(plan[1].id), lessThan(0));
    });

    test('один срок (дата и название) — одно напоминание', () {
      final items = [deadline(), deadline(), deadline(title: 'Другой')];
      expect(
        planReminders(
          items: items,
          daysBefore: 3,
          now: now,
          hideAmounts: false,
        ),
        hasLength(2),
      );
    });

    test('не больше 60 ближайших', () {
      final items = [
        for (var i = 0; i < 75; i++)
          deadline(
            title: 'Срок $i',
            dueDate: CalendarDate(2027, 1, 1 + i % 28),
          ),
      ];
      final plan = planReminders(
        items: items,
        daysBefore: 1,
        now: now,
        hideAmounts: false,
      );
      expect(plan, hasLength(maxReminders));
      final all = planReminders(
        items: items.take(60).toList(),
        daysBefore: 1,
        now: now,
        hideAmounts: false,
      );
      expect(plan.first.fireAtUtcMs, all.first.fireAtUtcMs);
      for (var i = 1; i < plan.length; i++) {
        expect(
          plan[i].fireAtUtcMs,
          greaterThanOrEqualTo(plan[i - 1].fireAtUtcMs),
        );
      }
    });

    test(
      'идентификатор стабилен, свой префикс, зависит от срока и числа дней',
      () {
        String id(int days, {String title = 'Платежи контрагентам'}) =>
            planReminders(
              items: [deadline(title: title)],
              daysBefore: days,
              now: now,
              hideAmounts: false,
            ).single.id;
        expect(id(3), id(3));
        expect(id(3).startsWith('niysa.reminder.'), isTrue);
        expect(id(3), isNot(id(1)));
        expect(id(3), isNot(id(3, title: 'Другой')));
        final same = planReminders(
          items: one(),
          daysBefore: 3,
          now: now,
          hideAmounts: false,
        ).single.id;
        final withoutAmount = planReminders(
          items: one(amount: null),
          daysBefore: 3,
          now: now,
          hideAmounts: true,
        ).single.id;
        expect(
          withoutAmount,
          same,
          reason: 'сумма и «Скрывать суммы» не меняют идентификатор',
        );
      },
    );
  });
}
