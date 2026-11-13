/// Сокращённые суммы для осей и подписей графиков: «1,5» при единице «млн ₽», «380» при «тыс. ₽». Точные суммы показывает
/// `formatKopecks`, здесь только компактная запись. Только целочисленная арифметика, настоящий минус (U+2212), между
/// разрядами неразрывный пробел.
library;

const String _nbsp = '\u{A0}';
const String _minus = '\u{2212}';

/// Единица оси: рубли, тысячи рублей, миллионы рублей.
enum AxisUnit {
  rubles(100, '₽'),
  thousands(100000, 'тыс.$_nbsp₽'),
  millions(100000000, 'млн$_nbsp₽');

  const AxisUnit(this.kopecks, this.label);

  /// Сколько копеек в одной единице.
  final int kopecks;

  /// Подпись единицы для строки под заголовком графика («млн ₽»): между словом и знаком рубля неразрывный пробел.
  final String label;
}

/// Единица по самому большому по модулю значению: от миллиона рублей — миллионы, от десяти тысяч — тысячи, иначе рубли.
AxisUnit axisUnitFor(Iterable<int> kopecks) {
  var maxAbs = 0;
  for (final v in kopecks) {
    final a = v < 0 ? -v : v;
    if (a > maxAbs) maxAbs = a;
  }
  if (maxAbs >= 100000000) return AxisUnit.millions; // 1 000 000 ₽
  if (maxAbs >= 1000000) return AxisUnit.thousands; // 10 000 ₽
  return AxisUnit.rubles;
}

/// Значение в единице оси с [decimals] знаками после запятой (0 или 1): «1,5», «380», «−2 400». Половины округляются от
/// нуля; минус не ставится, если округлённое значение нулевое.
String formatAxisValue(int kopecks, AxisUnit unit, {int decimals = 0}) {
  final factor = decimals == 0 ? 1 : 10;
  final whole = (kopecks ~/ unit.kopecks).abs();
  final rest = kopecks.remainder(unit.kopecks).abs();
  final fraction = (rest * factor * 2 + unit.kopecks) ~/ (2 * unit.kopecks);
  final total = whole * factor + fraction;
  final integer = total ~/ factor;
  final out = StringBuffer();
  if (kopecks < 0 && total != 0) out.write(_minus);
  out.write(_group(integer));
  if (decimals > 0) out.write(',${(total % factor).toString()}');
  return out.toString();
}

/// Ось усечена: нуля на ней нет (все деления выше нуля или все ниже). Ноль на границе (самое нижнее деление 0 или самое верхнее 0)
/// не усечение: ось начинается с нуля. Пустой список делений — оси нет, усечения тоже.
bool axisIsTruncated(List<int> ticks) =>
    ticks.isNotEmpty && (ticks.first > 0 || ticks.last < 0);

/// Подпись деления оси Y в единице оси: у миллионов один знак после запятой («1,5», «2,4»), у тысяч и рублей целые.
String axisTickText(int kopecks, AxisUnit unit) =>
    formatAxisValue(kopecks, unit, decimals: unit == AxisUnit.millions ? 1 : 0);

/// Подпись «значение единица» для подписей у точек: «449 тыс. ₽», «1,5 млн ₽», «950 ₽».
String formatCompactKopecks(int kopecks) {
  final unit = axisUnitFor([kopecks]);
  final decimals = unit == AxisUnit.millions ? 1 : 0;
  var text = formatAxisValue(kopecks, unit, decimals: decimals);
  if (decimals == 1 && text.endsWith(',0')) {
    text = text.substring(0, text.length - 2);
  }
  return '$text$_nbsp${unit.label}';
}

/// Круглые деления оси в копейках от [minKopecks] до [maxKopecks] (с запасом до круглых значений), примерно [target]
/// делений. [includeZero] добавляет в диапазон ноль (столбцы). Если все значения равны, диапазон раздвигается.
List<int> niceTicks({
  required int minKopecks,
  required int maxKopecks,
  int target = 4,
  bool includeZero = false,
}) {
  var lo = minKopecks < maxKopecks ? minKopecks : maxKopecks;
  var hi = minKopecks < maxKopecks ? maxKopecks : minKopecks;
  if (includeZero) {
    if (lo > 0) lo = 0;
    if (hi < 0) hi = 0;
  }
  if (lo == hi) {
    final pad = (lo.abs() ~/ 10) > 10000 ? lo.abs() ~/ 10 : 10000;
    lo -= pad;
    hi += pad;
    if (includeZero && lo < 0 && minKopecks >= 0) lo = 0;
  }
  final step = _niceStep(hi - lo, target < 1 ? 1 : target);
  final first = _floorDiv(lo, step) * step;
  final last = -_floorDiv(-hi, step) * step;
  return [for (var v = first; v <= last; v += step) v];
}

/// Шаг из ряда 1, 2, 2,5, 5 × 10^k рублей (в копейках), не меньше одного рубля.
int _niceStep(int rangeKopecks, int target) {
  final raw = rangeKopecks ~/ target;
  var step = 100;
  const mantissas = [1, 2, 5];
  while (true) {
    for (final m in mantissas) {
      final candidate = step * m;
      if (candidate >= raw) return candidate;
      if (m == 2 && step >= 1000 && step * 5 ~/ 2 >= raw) return step * 5 ~/ 2;
    }
    step *= 10;
  }
}

int _floorDiv(int a, int b) => a >= 0 ? a ~/ b : -((-a + b - 1) ~/ b);

String _group(int value) {
  final digits = value.toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(_nbsp);
    out.write(digits[i]);
  }
  return out.toString();
}
