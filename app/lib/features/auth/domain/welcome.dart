/// Имя собственника для приветствия: не больше стольких рун (как на сервере, `models.MaxFirstNameLength`).
const int maxFirstNameRunes = 40;

/// Разбор поля `first_name` ответа активации. Нет поля, `null`, не строка, пустая или из одних пробелов строка — `null`;
/// иначе строка без пробелов по краям, обрезанная до [maxFirstNameRunes] рун (по рунам, а не по байтам: символ вне BMP не рвётся).
String? parseFirstName(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final runes = trimmed.runes;
  if (runes.length <= maxFirstNameRunes) return trimmed;
  return String.fromCharCodes(runes.take(maxFirstNameRunes)).trimRight();
}

/// Полное приветствие после первой активации («<Имя>, добро пожаловать»). С этапа 8Б короткого приветствия поверх «Обзора» нет: при
/// каждой разблокировке приветствием служит сам экран кода (имя для него `AuthCubit.greetingName`). Живёт только в памяти
/// (`AuthCubit`), показывается один раз. [firstName] пуст (`null`), если имени нет: тогда «Добро пожаловать».
///
/// Имя персональное: в `toString` его нет, `==` и `hashCode` не заданы (приветствие не лежит ни в одном состоянии с `props`).
final class Welcome {
  const Welcome(this.firstName);

  final String? firstName;

  /// Приветствие без имени.
  bool get hasName => firstName != null;

  @override
  String toString() => 'Welcome(named: $hasName)';
}
