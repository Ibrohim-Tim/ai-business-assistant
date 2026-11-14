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

/// Значение в единице оси с [decimals] знаками после запятой (0, 1, 2…): «1,5», «1,75», «380», «−2 400». Половины округляются от
/// нуля; минус не ставится, если округлённое значение нулевое.
String formatAxisValue(int kopecks, AxisUnit unit, {int decimals = 0}) {
  var factor = 1;
  for (var i = 0; i < decimals; i++) {
    factor *= 10;
  }
  final whole = (kopecks ~/ unit.kopecks).abs();
  final rest = kopecks.remainder(unit.kopecks).abs();
  final fraction = (rest * factor * 2 + unit.kopecks) ~/ (2 * unit.kopecks);
  final total = whole * factor + fraction;
  final integer = total ~/ factor;
  final out = StringBuffer();
  if (kopecks < 0 && total != 0) out.write(_minus);
  out.write(_group(integer));
  if (decimals > 0) {
    out.write(',${(total % factor).toString().padLeft(decimals, '0')}');
  }
  return out.toString();
}

/// Ось усечена: нуля на ней нет (все деления выше нуля или все ниже). Ноль на границе (самое нижнее деление 0 или самое верхнее 0)
/// не усечение: ось начинается с нуля. Пустой список делений — оси нет, усечения тоже.
bool axisIsTruncated(List<int> ticks) =>
    ticks.isNotEmpty && (ticks.first > 0 || ticks.last < 0);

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

/// Деления оси Y: от 3 до 5 штук с ровным шагом из ряда 1, 2, 2,5, 5 × 10^n рублей. Берётся самый мелкий шаг, при котором делений
/// не больше пяти (так подписей получается как можно больше, но не больше пяти). [includeZero] добавляет в диапазон ноль.
/// Если все значения равны, диапазон раздвигается вокруг них.
List<int> axisTicks({
  required int minKopecks,
  required int maxKopecks,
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
  for (var power = 100; power <= 100000000000000; power *= 10) {
    for (final step in [power, power * 2, power * 25 ~/ 10, power * 5]) {
      final first = _floorDiv(lo, step) * step;
      final last = -_floorDiv(-hi, step) * step;
      if ((last - first) ~/ step + 1 <= 5) {
        final ticks = [for (var v = first; v <= last; v += step) v];
        // диапазон уже одного шага (меньше рубля): добавляется деление сверху, чтобы подписей было не меньше трёх
        while (ticks.length < 3) {
          ticks.add(ticks.last + step);
        }
        return ticks;
      }
    }
  }
  return [lo, hi];
}

/// Единица и число знаков подписей оси: у всех подписей одно и то же, подписи без дублей и без округления.
class AxisScale {
  const AxisScale(this.unit, this.decimals);

  final AxisUnit unit;
  final int decimals;

  String format(int kopecks) =>
      formatAxisValue(kopecks, unit, decimals: decimals);
}

/// Единица и знаки по делениям оси (а не только по величине значений): берётся самая крупная единица, в которой все
/// деления записываются точно (без округления) и подписи различаются. Миллионы (с 1 000 000 ₽ по модулю) с 0–2 знаками, затем
/// тысячи (с 10 000 ₽) с 0–2 знаками, иначе рубли. Так 1,50 / 1,75 / 2,00 остаются в «млн ₽», а 1 505 / 1 510 уходят в «тыс. ₽».
AxisScale axisScaleFor(List<int> ticks) {
  var maxAbs = 0;
  for (final t in ticks) {
    final a = t < 0 ? -t : t;
    if (a > maxAbs) maxAbs = a;
  }
  final candidates = <AxisScale>[
    if (maxAbs >= 100000000) ...[
      const AxisScale(AxisUnit.millions, 0),
      const AxisScale(AxisUnit.millions, 1),
      const AxisScale(AxisUnit.millions, 2),
    ],
    if (maxAbs >= 1000000) ...[
      const AxisScale(AxisUnit.thousands, 0),
      const AxisScale(AxisUnit.thousands, 1),
      const AxisScale(AxisUnit.thousands, 2),
    ],
  ];
  for (final c in candidates) {
    var unitPart = c.unit.kopecks;
    for (var i = 0; i < c.decimals; i++) {
      unitPart ~/= 10;
    }
    if (ticks.any((t) => t % unitPart != 0)) continue;
    return c;
  }
  return const AxisScale(AxisUnit.rubles, 0);
}
