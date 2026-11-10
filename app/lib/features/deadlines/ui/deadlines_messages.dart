import '../../../core/format/calendar_date.dart';
import '../data/deadlines_models.dart';

const String deadlinesTitle = 'Сроки';
const String deadlinesSubtitle = 'Ближайшие сроки из вашего списка';
const String nearestLabel = 'Ближайший';

/// Сумма срока неизвестна: не «0 ₽».
const String unknownAmountText = 'Сумма пока неизвестна.';

/// Сроков нет вовсе (после даты данных ни одного).
const String noDeadlinesText = 'Ближайших сроков нет.';

/// «через 7 дней», «через 1 день», «через 22 дня»; срок сегодня — «сегодня».
String daysUntilText(int days) {
  if (days == 0) return 'сегодня';
  final lastTwo = days % 100, last = days % 10;
  final word = (last == 1 && lastTwo != 11)
      ? 'день'
      : (last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14))
      ? 'дня'
      : 'дней';
  return 'через $days $word';
}

/// Дата срока: «6 октября»; с годом («6 октября 2027»), если год срока не совпадает с годом даты данных или даты данных
/// нет (тогда год нечем сверить).
String deadlineDateText(DeadlineItem item, CalendarDate? asOf) =>
    asOf != null && item.dueDate.year == asOf.year
    ? formatDayMonth(item.dueDate)
    : formatLongDate(item.dueDate);
