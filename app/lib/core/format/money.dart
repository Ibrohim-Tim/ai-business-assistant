const String _nbsp = '\u{A0}'; // неразрывный пробел
const String _minus = '\u{2212}'; // настоящий минус, не дефис
const String _ruble = '\u{20BD}'; // знак рубля

/// Сумма из копеек: «1 234 567 ₽», «−1 250 ₽»; копейки показываются, только когда они не нулевые
/// («1 234,50 ₽», «−0,05 ₽»).
///
/// Только целочисленная арифметика: сумма не проходит через `double`, поэтому копейки не теряются и
/// не плывут. Между разрядами и перед «₽» стоит неразрывный пробел, минус настоящий (U+2212), как в
/// текстах карточки на сервере (`format.Rubles`). Сервер округляет до рублей, клиент копейки не
/// отбрасывает: сумма на экране равна сумме в отчёте.
String formatKopecks(int kopecks) {
  // `~/` и `remainder` считают от нуля, поэтому у -0,05 ₽ рубли 0, копейки 5 и знак остаётся отдельно;
  // `abs()` берётся от маленьких частей, а не от всей суммы (у минимального int он переполнился бы).
  final rubles = (kopecks ~/ 100).abs();
  final cents = kopecks.remainder(100).abs();
  final out = StringBuffer();
  if (kopecks < 0) out.write(_minus);
  out.write(_group(rubles));
  if (cents != 0) out.write(',${cents.toString().padLeft(2, '0')}');
  out
    ..write(_nbsp)
    ..write(_ruble);
  return out.toString();
}

/// Неотрицательное число с разрядами по три знака, разделёнными неразрывным пробелом.
String _group(int value) {
  final digits = value.toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(_nbsp);
    out.write(digits[i]);
  }
  return out.toString();
}
