/// Свой код входа: столько цифр, ни больше ни меньше.
const int pinLength = 5;

/// Почему придуманный код не принят.
enum PinProblem {
  /// Не ровно [pinLength] цифр (на экране с клавиатурой цифр так не бывает, правило защищает логику).
  notFiveDigits,

  /// Все цифры одинаковые или идут подряд по возрастанию либо убыванию на единицу: 00000, 12345, 54321, 01234.
  tooSimple,
}

/// Ровно [pinLength] цифр `0`-`9` (только ASCII).
bool isPinFormat(String pin) {
  if (pin.length != pinLength) return false;
  for (final unit in pin.codeUnits) {
    if (unit < 0x30 || unit > 0x39) return false;
  }
  return true;
}

/// Все цифры одинаковые: 00000, 77777.
bool isRepeatedPin(String pin) {
  if (!isPinFormat(pin)) return false;
  for (var i = 1; i < pin.length; i++) {
    if (pin.codeUnitAt(i) != pin.codeUnitAt(0)) return false;
  }
  return true;
}

/// Каждая следующая цифра на единицу больше (12345, 01234, 56789) или на единицу меньше (54321, 98765) предыдущей на всей длине.
/// Перехода через границу нет: 89012 не последовательность.
bool isSequentialPin(String pin) {
  if (!isPinFormat(pin)) return false;
  final step = pin.codeUnitAt(1) - pin.codeUnitAt(0);
  if (step != 1 && step != -1) return false;
  for (var i = 2; i < pin.length; i++) {
    if (pin.codeUnitAt(i) - pin.codeUnitAt(i - 1) != step) return false;
  }
  return true;
}

/// Проверка нового кода; `null` — код годится.
PinProblem? checkNewPin(String pin) {
  if (!isPinFormat(pin)) return PinProblem.notFiveDigits;
  if (isRepeatedPin(pin) || isSequentialPin(pin)) return PinProblem.tooSimple;
  return null;
}

/// Неверных вводов подряд, после которых включается пауза.
const int pinPauseAfterFailures = 5;

/// Длина паузы после [pinPauseAfterFailures] неверных вводов.
const Duration pinPauseDuration = Duration(seconds: 30);

/// Неверных вводов подряд, после которых данные на телефоне стираются.
const int pinWipeAfterFailures = 10;
