/// Автоблокировка: через сколько времени в фоне приложение просит код снова. Значение лежит в Keychain рядом с кодом (слабое
/// значение не должно переживать удаление приложения), по умолчанию 5 минут (как было до настройки).
enum AutoLock {
  /// При любом уходе приложения в фон. Системные окна (Face ID, разрешение на уведомления) фоном не считаются: они дают только
  /// `inactive`, а решение принимается по событиям `hidden` и `paused`.
  immediately('now', Duration.zero),
  oneMinute('1m', Duration(minutes: 1)),
  fiveMinutes('5m', Duration(minutes: 5)),
  fifteenMinutes('15m', Duration(minutes: 15));

  const AutoLock(this.code, this.after);

  /// Значение в Keychain (закрытый список, не меняется между версиями).
  final String code;

  /// Сколько приложение может быть в фоне без блокировки; ноль — блокировать при любом уходе.
  final Duration after;

  static const AutoLock byDefault = AutoLock.fiveMinutes;

  /// Нераспознанное или пустое значение читается как умолчание.
  static AutoLock fromCode(Object? code) =>
      values.firstWhere((v) => v.code == code, orElse: () => byDefault);

  /// Нужна ли блокировка, если приложение было в фоне [away]: у «сразу» любое время, у остальных строго больше срока.
  bool locksAfter(Duration away) =>
      after == Duration.zero ? true : away > after;
}
