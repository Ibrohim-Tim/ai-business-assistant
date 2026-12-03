import '../../../core/format/amount_mask.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/format/money.dart';
import '../../../core/time/app_clock.dart' show moscowOffset;
import '../../../core/notifications/reminder_scheduler.dart';
import '../../deadlines/data/deadlines_models.dart';

/// Не больше стольких напоминаний сразу: iOS хранит не более 64 запланированных, остальное — запас.
const int maxReminders = 60;

/// Час показа по Москве (10:00, то есть 07:00 UTC; Москва без летнего времени).
const int reminderMoscowHour = 10;

/// Заголовок напоминания: название срока как в списке «Сроков».
String reminderTitle(String deadlineTitle) => deadlineTitle;

/// Текст напоминания: «Срок 6 октября» и, если сумма известна и суммы не скрыты, «: 380 000 ₽». Советов в тексте нет.
String reminderBody(DeadlineItem item, {required bool hideAmounts}) {
  final date = 'Срок ${formatDayMonth(item.dueDate)}';
  final amount = item.amountKopecks;
  if (amount == null || hideAmounts) return date;
  return '$date: ${formatKopecks(amount)}';
}

/// Расписание напоминаний по срокам: за [daysBefore] дней до срока в 10:00 по Москве. Срок, чьё время показа уже прошло ([now], момент
/// в UTC), пропускается. Не больше [maxReminders] ближайших. Один срок (дата и название) даёт одно напоминание. Идентификатор
/// стабилен: пересчёт не плодит дубли. При [hideAmounts] сумм в тексте нет вообще.
List<PlannedReminder> planReminders({
  required List<DeadlineItem> items,
  required int daysBefore,
  required DateTime now,
  required bool hideAmounts,
}) {
  if (daysBefore <= 0) return const [];
  final nowMs = now.toUtc().millisecondsSinceEpoch;
  final seen = <String>{};
  final planned = <PlannedReminder>[];
  for (final item in items) {
    final key =
        '${item.dueDate.year}-${item.dueDate.month}-${item.dueDate.day}|${item.title}';
    if (!seen.add(key)) continue;
    final fire = DateTime.utc(
      item.dueDate.year,
      item.dueDate.month,
      item.dueDate.day - daysBefore,
      reminderMoscowHour - moscowOffset.inHours,
    ).millisecondsSinceEpoch;
    if (fire <= nowMs) continue;
    final body = reminderBody(item, hideAmounts: hideAmounts);
    planned.add(
      PlannedReminder(
        id: 'niysa.reminder.${_stable('$key|$daysBefore')}',
        fireAtUtcMs: fire,
        title: reminderTitle(item.title),
        // при скрытых суммах текст уже без них; лишняя страховка на случай суммы в названии срока
        body: hideAmounts ? maskAmounts(body) : body,
      ),
    );
  }
  planned.sort((a, b) {
    final c = a.fireAtUtcMs.compareTo(b.fireAtUtcMs);
    return c != 0 ? c : a.id.compareTo(b.id);
  });
  return planned.length > maxReminders
      ? planned.sublist(0, maxReminders)
      : planned;
}

/// FNV-1a, 32 бита: короткий стабильный идентификатор срока.
String _stable(String text) {
  var h = 2166136261;
  for (final unit in text.codeUnits) {
    h = ((h ^ unit) * 16777619) & 4294967295;
  }
  return h.toRadixString(16).padLeft(8, '0');
}
