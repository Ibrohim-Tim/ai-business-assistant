import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/notifications/reminder_scheduler.dart'
    show PlannedReminder;
import 'package:app/features/deadlines/data/deadlines_models.dart';
import 'package:app/features/settings/data/reminder_prefs.dart';
import 'package:app/features/settings/domain/reminder_plan.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/deadlines_fixture.dart' show deadline;

// Расписание с личными настройками сроков: личное главнее общего, ключ срока, id напоминания зависит от числа дней.

DateTime moscow10(int y, int m, int d) => DateTime.utc(y, m, d, 7);

final CalendarDate due1 = CalendarDate(2026, 10, 6);
final CalendarDate due2 = CalendarDate(2026, 10, 26);

List<DeadlineItem> two() => [
  deadline(dueDate: due1),
  deadline(title: 'РСВ', dueDate: due2, amount: null),
];

String key(String title, CalendarDate d) => deadlineKey(title, d);

void main() {
  final now = DateTime.utc(2026, 9, 30, 9);

  List<PlannedReminder> plan({
    int days = 3,
    Map<String, PersonalReminder> personal = const {},
    bool hide = false,
  }) => planReminders(
    items: two(),
    daysBefore: days,
    now: now,
    hideAmounts: hide,
    personal: personal,
  );

  test('без личных настроек: общий выбор, как раньше', () {
    final p = plan();
    expect(p.map((r) => r.fireAtUtcMs), [
      moscow10(2026, 10, 3).millisecondsSinceEpoch,
      moscow10(2026, 10, 23).millisecondsSinceEpoch,
    ]);
  });

  test('личное «за 1 день» меняет только свой срок', () {
    final p = plan(
      personal: {
        key('Платежи контрагентам', due1): const PersonalReminder.on(1),
      },
    );
    expect(p.map((r) => r.fireAtUtcMs), [
      moscow10(2026, 10, 5).millisecondsSinceEpoch,
      moscow10(2026, 10, 23).millisecondsSinceEpoch,
    ]);
  });

  test('личное «в день срока»: напоминание в 10:00 дня срока', () {
    final p = plan(personal: {key('РСВ', due2): const PersonalReminder.on(0)});
    expect(p.last.fireAtUtcMs, moscow10(2026, 10, 26).millisecondsSinceEpoch);
  });

  test('личное «выключено» снимает напоминание при включённом общем', () {
    final p = plan(personal: {key('РСВ', due2): const PersonalReminder.off()});
    expect(p, hasLength(1));
    expect(p.single.title, 'Платежи контрагентам');
  });

  test('общий выключен: напоминание только у срока с личным «включено»', () {
    expect(plan(days: 0), isEmpty);
    final p = plan(
      days: 0,
      personal: {key('РСВ', due2): const PersonalReminder.on(3)},
    );
    expect(p, hasLength(1));
    expect(p.single.fireAtUtcMs, moscow10(2026, 10, 23).millisecondsSinceEpoch);
  });

  test('личное «в день срока» работает и при выключенном общем', () {
    final p = plan(
      days: 0,
      personal: {
        key('Платежи контрагентам', due1): const PersonalReminder.on(0),
      },
    );
    expect(p, hasLength(1));
    expect(p.single.fireAtUtcMs, moscow10(2026, 10, 6).millisecondsSinceEpoch);
  });

  test(
    'личная настройка прежней даты срока на срок с новой датой не действует',
    () {
      // срок переехал с 6 на 8 октября: ключ прежнего срока теперь не совпадает, новый идёт «как в настройках»
      final moved = [deadline(dueDate: CalendarDate(2026, 10, 8))];
      final p = planReminders(
        items: moved,
        daysBefore: 3,
        now: now,
        hideAmounts: false,
        personal: {
          key('Платежи контрагентам', due1): const PersonalReminder.off(),
        },
      );
      expect(p, hasLength(1));
      expect(
        p.single.fireAtUtcMs,
        moscow10(2026, 10, 5).millisecondsSinceEpoch,
      );
    },
  );

  test(
    'срок, чьё время напоминания уже прошло, не ставится и при личном выборе',
    () {
      final p = planReminders(
        items: [deadline(dueDate: CalendarDate(2026, 9, 30))],
        daysBefore: 0,
        now: now,
        hideAmounts: false,
        personal: {
          key('Платежи контрагентам', CalendarDate(2026, 9, 30)):
              const PersonalReminder.on(0),
        },
      );
      expect(p, isEmpty);
    },
  );

  test('другие дни дают другой идентификатор, те же дни дают тот же', () {
    final a = plan(personal: {key('РСВ', due2): const PersonalReminder.on(1)});
    final b = plan(personal: {key('РСВ', due2): const PersonalReminder.on(1)});
    final c = plan(personal: {key('РСВ', due2): const PersonalReminder.on(3)});
    expect(a.last.id, b.last.id);
    expect(a.last.id, isNot(c.last.id));
  });

  test('скрытые суммы: в тексте личного напоминания суммы нет', () {
    final p = plan(
      hide: true,
      personal: {
        key('Платежи контрагентам', due1): const PersonalReminder.on(1),
      },
    );
    expect(p.first.body, isNot(contains('₽')));
    expect(p.first.body, isNot(contains('380')));
  });
}
