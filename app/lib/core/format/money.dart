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

/// Целые рубли без копеек: «1 381 581 ₽», минус 11 265 ₽ с настоящим минусом. Копейки в прогнозе были бы ложной точностью. Половина
/// округляется от нуля.
String formatWholeRubles(int kopecks) {
  final rubles = (kopecks.abs() + 50) ~/ 100;
  return formatKopecks(
    kopecks < 0 && rubles != 0 ? -rubles * 100 : rubles * 100,
  );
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

/// Изменение суммы со знаком: «+60 000 ₽», «−4 000 ₽», «0 ₽» (нулю знак не ставится).
String formatSignedKopecks(int kopecks) =>
    kopecks > 0 ? '+${formatKopecks(kopecks)}' : formatKopecks(kopecks);

/// Изменение в процентах из сотых долей процента (`bps`) целым числом без пробела, как в строках сервера: «+7%», «−3%», «0%».
/// Только целочисленная арифметика, половина округляется от нуля; знак не ставится, если округлённое значение нулевое.
String formatSignedPercentBps(int bps) {
  final whole = (bps.abs() + 50) ~/ 100;
  final sign = whole == 0 ? '' : (bps < 0 ? _minus : '+');
  return '$sign$whole%';
}

/// Доля в процентах из сотых долей процента без знака у положительных: «39%». Отрицательная (на всякий случай) с настоящим
/// минусом; нулевое после округления — без знака.
String formatPercentBps(int bps) {
  final whole = (bps.abs() + 50) ~/ 100;
  return '${bps < 0 && whole != 0 ? _minus : ''}$whole%';
}

/// Доля в процентах с одним знаком после запятой из сотых долей процента: «56,7%», «−2,5%», «0,0%». Только целочисленная арифметика,
/// половина округляется от нуля; знак не ставится, если округлённое значение нулевое.
String formatPercentTenthsBps(int bps) {
  final tenths = (bps.abs() + 5) ~/ 10;
  final sign = bps < 0 && tenths != 0 ? _minus : '';
  return '$sign${tenths ~/ 10},${tenths % 10}%';
}
