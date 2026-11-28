import 'pin_rules.dart';

// Подсказка о попытках после неверного кода (8К): сколько ввода осталось до паузы и до сброса входа. Склонение по-русски в одной
// функции: 1 попытка, 2–4 попытки, 5–20 попыток, 21 попытка, 22 попытки, 25 попыток, 111 попыток.

String _plural(int n, String one, String few, String many) {
  final mod100 = n.abs() % 100;
  final mod10 = n.abs() % 10;
  if (mod100 >= 11 && mod100 <= 14) return many;
  if (mod10 == 1) return one;
  if (mod10 >= 2 && mod10 <= 4) return few;
  return many;
}

/// «попытка», «попытки», «попыток» для числа [n].
String pinAttemptsWord(int n) => _plural(n, 'попытка', 'попытки', 'попыток');

/// «секунду», «секунды», «секунд» для числа [n] («Подождите 21 секунду»).
String pinSecondsWord(int n) => _plural(n, 'секунду', 'секунды', 'секунд');

/// Подпись, пока ввод закрыт паузой: «Подождите N с».
String pinPauseWaitText(int seconds) => 'Подождите $seconds с';

/// Подсказка под точками после [failures]-го неверного кода подряд. До паузы (1–4): «Осталось N попытка/попытки/попыток» (N = 5 − неверных).
/// На пятом (пауза [paused]) подсказки нет, вместо неё подпись «Подождите N с». После паузы (6–9): «Осталось N попытки/попыток до сброса
/// входа» (N = 10 − неверных). Десятый (сброс) и значения вне 1…9 — `null`.
String? pinAttemptsHint(int failures, {required bool paused}) {
  if (paused || failures < 1 || failures >= pinWipeAfterFailures) return null;
  if (failures < pinPauseAfterFailures) {
    final left = pinPauseAfterFailures - failures;
    return 'Осталось $left ${pinAttemptsWord(left)}';
  }
  if (failures == pinPauseAfterFailures) return null;
  final left = pinWipeAfterFailures - failures;
  return 'Осталось $left ${pinAttemptsWord(left)} до сброса входа';
}

/// Что читает экран-читалка после неверного кода: «Неверный код. Осталось N попыток» или «Неверный код. Подождите N секунд».
String pinWrongAnnouncement(
  int failures, {
  required bool paused,
  required int pauseSeconds,
}) {
  if (paused) {
    return 'Неверный код. Подождите $pauseSeconds ${pinSecondsWord(pauseSeconds)}';
  }
  final hint = pinAttemptsHint(failures, paused: false);
  return hint == null ? 'Неверный код' : 'Неверный код. $hint';
}
