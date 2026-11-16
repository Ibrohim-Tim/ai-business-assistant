import '../format/calendar_date.dart';

/// Часы приложения: функция «сейчас». Это ЕДИНСТВЕННОЕ место в `lib/`, где читается системное время (охрана
/// `test/core/time/no_direct_now_test.dart`); всё остальное получает время из часов, поэтому тесты задают его сами.
typedef Clock = DateTime Function();

/// Системное время. Больше нигде в `lib/` `DateTime.now` не вызывается и не передаётся.
DateTime systemNow() => DateTime.now();

/// Часы с доступом к «сегодня» по Москве. Их создаёт `startApp` (из параметра `clock` или системные) и раздаёт экранам через
/// `RepositoryProvider<AppClock>`; тихой подстановки системного времени на экранах нет.
class AppClock {
  const AppClock(this.now);

  /// Системные часы.
  const AppClock.system() : now = systemNow;

  final Clock now;

  /// Сегодняшняя дата по Москве (то, что считает сервер для подписки и сроков).
  CalendarDate moscowToday() => moscowDateOf(now());
}

/// Москва без перехода на летнее время: UTC+3 круглый год (с 2014 года). Дата считается по моменту в UTC плюс три часа,
/// поэтому не зависит от часового пояса телефона, а около полуночи по Москве меняется ровно в 00:00 по Москве.
const Duration moscowOffset = Duration(hours: 3);

CalendarDate moscowDateOf(DateTime moment) {
  final moscow = moment.toUtc().add(moscowOffset);
  return CalendarDate(moscow.year, moscow.month, moscow.day);
}
