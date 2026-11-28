import '../../../core/time/app_clock.dart' show Clock;

/// Часть суток для приветствия («Доброе утро, Алексей»). Границы по ЛОКАЛЬНОМУ времени телефона (человек видит свои часы), начало
/// включительно: утро 05:00–11:59, день 12:00–17:59, вечер 18:00–22:59, ночь 23:00–04:59.
enum DayPart { morning, day, evening, night }

/// Часы, с которых начинается часть суток (локальное время).
const int morningStartsAt = 5;
const int dayStartsAt = 12;
const int eveningStartsAt = 18;
const int nightStartsAt = 23;

/// Часть суток для момента [local] (часы берутся как есть, поэтому момент должен быть уже локальным; момент из часов приложения
/// переводит [dayPartOf]).
DayPart dayPartAt(DateTime local) {
  final hour = local.hour;
  if (hour >= nightStartsAt || hour < morningStartsAt) return DayPart.night;
  if (hour >= eveningStartsAt) return DayPart.evening;
  if (hour >= dayStartsAt) return DayPart.day;
  return DayPart.morning;
}

/// Часть суток по часам приложения ([Clock] из `AppClock`): момент переводится в локальное время телефона.
DayPart dayPartOf(Clock now) => dayPartAt(now().toLocal());

/// Текст приветствия: «Доброе утро», «Добрый день», «Добрый вечер», «Доброй ночи»; с именем «Доброе утро, Алексей» (запятая и
/// пробел), без имени (`null` или пустое) только фраза.
String greetingText(DayPart part, String? firstName) {
  final phrase = switch (part) {
    DayPart.morning => 'Доброе утро',
    DayPart.day => 'Добрый день',
    DayPart.evening => 'Добрый вечер',
    DayPart.night => 'Доброй ночи',
  };
  final name = firstName?.trim();
  return (name == null || name.isEmpty) ? phrase : '$phrase, $name';
}

/// Приветствие по часам приложения.
String greetingNow(Clock now, String? firstName) =>
    greetingText(dayPartOf(now), firstName);

/// Две строки приветствия на экране разблокировки: «Доброе утро,» и имя («Ибрагим»). Без имени одна строка («Доброе утро»), без
/// запятой.
({String first, String? second}) greetingLines(
  DayPart part,
  String? firstName,
) {
  final phrase = greetingText(part, null);
  final name = firstName?.trim();
  if (name == null || name.isEmpty) return (first: phrase, second: null);
  return (first: '$phrase,', second: name);
}

/// Приветствие первого входа: «Добро пожаловать,» и имя; без имени «Добро пожаловать».
({String first, String? second}) welcomeLines(String? firstName) {
  const phrase = 'Добро пожаловать';
  final name = firstName?.trim();
  if (name == null || name.isEmpty) return (first: phrase, second: null);
  return (first: '$phrase,', second: name);
}
