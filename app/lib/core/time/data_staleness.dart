import '../format/calendar_date.dart';

/// Через сколько суток дата данных считается устаревшей: старше этого срока над данными показывается плашка «Данные на …
/// Они могли устареть». Ровно столько суток — ещё свежие данные, больше — устаревшие. Значение записано в `app/README.md`.
const int staleDataAfterDays = 3;

/// Целых суток от [from] до [to] (отрицательно, если [to] раньше). Даты календарные: сутки считаются по UTC без переходов
/// на летнее время, поэтому каждый день ровно 24 часа.
int daysBetween(CalendarDate from, CalendarDate to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// Данные на [asOf] устарели относительно [today]. Нет даты — не устарели (ошибки и плашки нет); дата в будущем — тоже
/// не устарели (часы телефона или сервера разошлись, это не повод пугать).
bool isDataStale(CalendarDate? asOf, CalendarDate today) =>
    asOf != null && daysBetween(asOf, today) > staleDataAfterDays;

/// Самая старая из дат (пропуская пустые); `null`, если дат нет.
CalendarDate? oldestDate(Iterable<CalendarDate?> dates) {
  CalendarDate? oldest;
  for (final date in dates) {
    if (date == null) continue;
    if (oldest == null || daysBetween(date, oldest) > 0) oldest = date;
  }
  return oldest;
}
