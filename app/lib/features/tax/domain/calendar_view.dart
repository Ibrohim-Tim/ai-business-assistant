import '../../../core/format/calendar_date.dart';
import '../../../core/format/month_grid.dart';
import '../../../core/format/plural.dart';
import '../../money/domain/money_view.dart' show addDays;
import '../../settings/data/reminder_prefs.dart';
import '../../../core/storage/settings_store.dart' show ReminderChoice;
import '../data/tax_models.dart';

/// Вид суммы срока для точки на дате: известна, оценка, без суммы.
enum DotKind { known, estimate, unknown }

DotKind dotKindOf(TaxAmountTag tag) => switch (tag) {
  TaxAmountTag.known => DotKind.known,
  TaxAmountTag.estimate => DotKind.estimate,
  TaxAmountTag.unknown => DotKind.unknown,
};

/// Какие месяцы можно листать: от месяца до даты данных (назад можно на один месяц) до последнего месяца со сроком, но не дальше шести
/// месяцев вперёд от месяца даты данных. Нет сроков или все они раньше — только месяц даты данных.
class CalendarMonths {
  const CalendarMonths(this.min, this.max);

  final YearMonth min;
  final YearMonth max;

  bool contains(YearMonth m) => m >= min && m <= max;

  YearMonth clamp(YearMonth m) => m < min ? min : (m > max ? max : m);
}

/// Сколько месяцев вперёд от месяца даты данных календарь не пересекает.
const int calendarMonthsAhead = 6;

CalendarMonths calendarMonthRange({
  required CalendarDate asOf,
  required Iterable<CalendarDate> dueDates,
}) {
  final base = YearMonth.of(asOf);
  var last = base;
  for (final d in dueDates) {
    final m = YearMonth.of(d);
    if (m > last) last = m;
  }
  final cap = base.addMonths(calendarMonthsAhead);
  return CalendarMonths(base.addMonths(-1), last > cap ? cap : last);
}

/// Сроки по датам (дата без времени).
Map<CalendarDate, List<TaxCalendarItem>> itemsByDate(
  Iterable<TaxCalendarItem> items,
) {
  final out = <CalendarDate, List<TaxCalendarItem>>{};
  for (final i in items) {
    out.putIfAbsent(i.dueDate, () => []).add(i);
  }
  return out;
}

/// Точки на дате: по одной на каждый вид суммы, который есть у её сроков, в порядке «известна, оценка, без суммы».
List<DotKind> dotsOf(Iterable<TaxCalendarItem> onDate) {
  final kinds = {for (final i in onDate) dotKindOf(i.tag)};
  return [
    for (final k in DotKind.values)
      if (kinds.contains(k)) k,
  ];
}

/// Дата, выбранная при открытии: ближайший срок не раньше [today]; сроков впереди нет — `null`.
CalendarDate? defaultSelectedDate({
  required CalendarDate today,
  required Iterable<CalendarDate> dueDates,
}) {
  CalendarDate? best;
  for (final d in dueDates) {
    if (d.sortKey < today.sortKey) continue;
    if (best == null || d.sortKey < best.sortKey) best = d;
  }
  return best;
}

/// Выбранная дата для показанного месяца [month] (после листания и обновления данных): если [current] лежит в этом месяце и срок на неё
/// ещё есть, она остаётся; иначе ближайший к [today] срок месяца: первый не раньше [today] (в текущем месяце это сегодня, если на сегодня
/// есть срок, иначе ближайший будущий; в будущем месяце его первый срок), а будущих сроков в месяце нет (прошлый месяц или конец
/// текущего) — последний прошедший. Сроков в месяце нет — `null`: под сеткой остаётся только список ближайших сроков.
CalendarDate? selectedForMonth({
  required YearMonth month,
  required CalendarDate today,
  required Iterable<CalendarDate> dueDates,
  CalendarDate? current,
}) {
  final inMonth = <CalendarDate>{
    for (final d in dueDates)
      if (YearMonth.of(d) == month) d,
  }.toList()..sort((a, b) => a.sortKey.compareTo(b.sortKey));
  if (inMonth.isEmpty) return null;
  if (current != null && inMonth.contains(current)) return current;
  for (final d in inMonth) {
    if (d.sortKey >= today.sortKey) return d;
  }
  return inMonth.last;
}

/// Месяц, который показывается при открытии: месяц выбранной даты, иначе месяц «сегодня»; всегда внутри [months].
YearMonth initialMonth({
  required CalendarMonths months,
  required CalendarDate today,
  required CalendarDate? selected,
}) => months.clamp(YearMonth.of(selected ?? today));

/// Состояние напоминания срока для показа: включено ли и за сколько дней; [personal] — выбор сделан для этого срока, а не взят из общих.
class EffectiveReminder {
  const EffectiveReminder({
    required this.on,
    required this.days,
    required this.personal,
  });

  final bool on;
  final int days;
  final bool personal;
}

/// Эффективное состояние срока: личная настройка главнее; без неё следует общему выбору «Настроек» (выключен — не напоминать).
EffectiveReminder effectiveReminder({
  required PersonalReminder? personal,
  required ReminderChoice general,
}) {
  if (personal != null) {
    return EffectiveReminder(
      on: personal.on,
      days: personal.days,
      personal: true,
    );
  }
  return EffectiveReminder(
    on: general.enabled,
    days: general.days,
    personal: false,
  );
}

/// За сколько дней ставить личное напоминание при включении переключателя: как в «Настройках», если там «за 1 день» или «за 3 дня»;
/// при выключенном общем выборе и при «за 7 дней» (личного варианта «за 7» нет) — за 3 дня.
int personalDaysFor(ReminderChoice general) =>
    (general == ReminderChoice.oneDay || general == ReminderChoice.threeDays)
    ? general.days
    : 3;

/// «за 3 дня, 25 декабря в 10:00» или «в день срока, 28 декабря в 10:00»: когда придёт напоминание.
String reminderWhen(int days, CalendarDate due) {
  final at = '${_dayMonth(addDays(due, -days))} в 10:00';
  if (days == 0) return 'в день срока, $at';
  return 'за $days ${pluralRu(days, 'день', 'дня', 'дней')}, $at';
}

/// Название варианта в выборе: «За 1 день», «За 3 дня», «В день срока».
String reminderChoiceLabel(int days) => days == 0
    ? 'В день срока'
    : 'За $days ${pluralRu(days, 'день', 'дня', 'дней')}';

String _dayMonth(CalendarDate d) => formatDayMonth(d);

/// «28 дек»: день и сокращённый месяц (строка списка сроков).
String shortDate(CalendarDate d) => '${d.day} ${monthShortGenitive(d.month)}';
