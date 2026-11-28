import 'dart:math' as math;

import 'brand_motion.dart';

// Раскладка ленты знаков: чистые функции от размера экрана и времени, без Flutter и без случайных чисел. Одна «плитка» лежит
// вдоль направления движения; в плитке знаки идут в фиксированном порядке ([RibbonKind]), рассыпаны по всей ширине полосы без
// рядов и колонок, с небольшими поворотами. Плитка повторяется вдоль движения (лента зациклена): на экране видны несколько её
// копий подряд.
//
// Система координат ленты: `u` — вдоль движения (вниз и вправо под углом [ribbonAngleDeg] от вертикали), `w` — поперёк. Точка
// экрана (x, y) = (u·sinθ + w·cosθ, u·cosθ − w·sinθ), где θ — угол. Поперечное положение знака — доля ширины полосы, которую
// занимает экран (от угла до угла по `w`): золотое сечение (`frac(i · 0,618034 + c)`, равномерно разбрасывает точки без колонок),
// сжатое в [`_crossMargin`, 1 − `_crossMargin`], чтобы крупный знак не выходил за полосу. Продольное — `i · L / N` со сдвигом
// `_alongShift`, чтобы шаг вдоль ленты был неравномерным (без «рядов» и по u). Значения `_alongShift` подобраны перебором так, чтобы
// никакие три знака на экране не лежали почти на одной прямой (порог закреплён в `drifting_icons_test.dart`).

/// Виды знаков в порядке плитки (порядок фиксирован): первые пять — знаки индикатора `MoneyLoader`.
enum RibbonKind {
  rouble,
  chart,
  ai,
  calendar,
  shield,
  coins,
  wallet,
  truck,
  receipt,
  percent,
  pie,
  box,
  growth,
  bag,
  calculator,
  card,
  store,
}

/// Размеры знаков по порядку плитки.
const List<double> _sizeCycle = [
  88, 64, 100, 72, 80, 60, 94, 68, 84, 76, 98, 62, 90, 70, 78, 66, 74, //
];

/// Поворот знаков по порядку плитки, градусов (от −14 до +14).
const List<double> _rotationCycle = [
  -12, 9, -5, 14, -9, 4, -14, 7, -3, 12, -8, 11, -6, 3, -10, 6, -11, //
];

/// Золотое сечение: шаг порядка знаков от знака к знаку.
const double _golden = 0.618034;

/// Начальный сдвиг золотого ряда.
const double _crossOffset = 0.047;

/// Поля полосы по поперечной оси (доля ширины): знак с радиусом 0,4 · 100 pt остаётся в полосе на самом узком из проверяемых экранов.
const double _crossMargin = 0.09;

/// Небольшой сдвиг поперечного положения, доли шага между соседними положениями (от −0,1 до +0,1), по порядку знаков.
const List<double> _crossJitter = [
  -0.003,
  0.013,
  0.055,
  0.036,
  0.011,
  -0.009,
  0.022,
  0.054,
  0.039,
  0.006,
  -0.039,
  -0.023,
  -0.05,
  -0.041,
  -0.037,
  0.02,
  0.012, //
];

/// Сдвиг знака вдоль ленты, доли шага плитки (`L / N`): от −0,2 до +0,2, по порядку знаков.
const List<double> _alongShift = [
  0.036,
  0.125,
  0.134,
  0.058,
  -0.154,
  0.109,
  -0.003,
  -0.034,
  -0.154,
  0.142,
  0.016,
  0.111,
  -0.145,
  0.15,
  0.051,
  -0.142,
  0.007, //
];

/// Сколько знаков в плитке: все виды по одному.
final int ribbonTileCount = RibbonKind.values.length;

/// Размер знака по порядку плитки, pt; всегда в пределах [ribbonIconMinSize], [ribbonIconMaxSize].
double ribbonSizeOf(int slot) {
  final t = (_sizeCycle[slot] - 60) / 40; // 0…1 в наборе 60…100
  return ribbonIconMinSize + t * (ribbonIconMaxSize - ribbonIconMinSize);
}

double ribbonRotationOf(int slot) => _rotationCycle[slot] * math.pi / 180;

/// Поперечные доли знаков (0…1 от ширины полосы экрана) по порядку плитки. Порядок положений задаёт золотое сечение
/// (`frac(i · 0,618034 + c)`: соседние по номеру знаки далеко друг от друга по `w`, без колонок), сами положения — N равных
/// ступеней (так никакие два знака не оказываются почти на одной поперечной линии), чуть сдвинутые [_crossJitter].
final List<double> _crossFractions = _buildCrossFractions();

List<double> _buildCrossFractions() {
  final n = RibbonKind.values.length;
  final order = [for (var i = 0; i < n; i++) i]
    ..sort((a, b) {
      final fa = (a * _golden + _crossOffset) % 1.0;
      final fb = (b * _golden + _crossOffset) % 1.0;
      return fa.compareTo(fb);
    });
  final out = List<double>.filled(n, 0);
  for (var rank = 0; rank < n; rank++) {
    final slot = order[rank];
    final f = (rank + 0.5 + _crossJitter[slot]) / n;
    out[slot] = _crossMargin + (1 - 2 * _crossMargin) * f;
  }
  return out;
}

/// Поперечная доля знака (0…1 от ширины полосы экрана) по порядку плитки.
double ribbonCrossFractionOf(int slot) => _crossFractions[slot];

/// Положение знака вдоль плитки длиной [tile]: строго внутри (0, tile).
double ribbonAlongOf(int slot, double tile) =>
    tile * (slot + 0.5 + _alongShift[slot]) / ribbonTileCount;

double get _theta => ribbonAngleDeg * math.pi / 180;

/// Размер видимой области.
class RibbonViewport {
  const RibbonViewport(this.width, this.height);

  final double width;
  final double height;

  @override
  bool operator ==(Object other) =>
      other is RibbonViewport && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);
}

/// Ширина полосы по `w`, которую занимает экран (от угла до угла), и её начало.
({double start, double extent}) ribbonBand(RibbonViewport v) {
  final s = math.sin(_theta), c = math.cos(_theta);
  return (start: -v.height * s, extent: v.width * c + v.height * s);
}

/// Поперечная координата `w` знака по порядку плитки.
double ribbonCrossOf(RibbonViewport v, int slot) {
  final b = ribbonBand(v);
  return b.start + ribbonCrossFractionOf(slot) * b.extent;
}

/// Прозрачность знака с центром на высоте [y] экрана высотой [height]: у края (0 и [height]) и за ним 0, на расстоянии
/// `ribbonEdgeFade · height` от края и дальше — [ribbonIconOpacity]; между ними плавная ступень.
double ribbonOpacityAt(double y, double height) {
  final edge = math.min(y, height - y);
  final span = ribbonEdgeFade * height;
  if (span <= 0) return edge > 0 ? ribbonIconOpacity : 0;
  final t = (edge / span).clamp(0.0, 1.0);
  return ribbonIconOpacity * t * t * (3 - 2 * t);
}

/// Площадь части экрана, где центр знака считается видимым (внутри экрана и дальше половины ступени от верха и низа) и где вообще
/// бывают знаки по `w` (между полями полосы), pt². Считается суммой по строкам.
double _visibleBandArea(RibbonViewport v) {
  final s = math.sin(_theta), c = math.cos(_theta);
  final band = ribbonBand(v);
  final wLo = band.start + _crossMargin * band.extent;
  final wHi = band.start + (1 - _crossMargin) * band.extent;
  final margin = 0.5 * ribbonEdgeFade * v.height; // половина ступени
  const rows = 240;
  final y0 = margin, y1 = v.height - margin;
  final dy = (y1 - y0) / rows;
  var area = 0.0;
  for (var r = 0; r < rows; r++) {
    final y = y0 + (r + 0.5) * dy;
    // w = x·cosθ − y·sinθ в [wLo, wHi] и x в [0, W]
    final xLo = math.max(0.0, (wLo + y * s) / c);
    final xHi = math.min(v.width, (wHi + y * s) / c);
    if (xHi > xLo) area += (xHi - xLo) * dy;
  }
  return area;
}

/// Длина плитки для экрана, pt: такая, чтобы на экране в среднем было [ribbonTargetVisible] знаков. Знаки лежат по полосе
/// равномерно: плотность `N / (L · ширина между полями)`, видно «плотность × площадь видимой части». Длина в пределах
/// [ribbonMinTileLength], [ribbonMaxTileLength].
double ribbonTileLength(RibbonViewport v) {
  final band = ribbonBand(v);
  final between = (1 - 2 * _crossMargin) * band.extent;
  final l =
      ribbonTileCount * _visibleBandArea(v) / (between * ribbonTargetVisible);
  return l.clamp(ribbonMinTileLength, ribbonMaxTileLength);
}

/// Период ленты, секунд: за него лента сдвигается ровно на длину плитки, и раскладка возвращается в исходную.
double ribbonPeriodSeconds(RibbonViewport v) =>
    ribbonTileLength(v) / ribbonSpeedPtPerSec;

/// Знак плитки в системе ленты (до сдвига): для растра плитки.
class RibbonSlot {
  const RibbonSlot({
    required this.slot,
    required this.kind,
    required this.u,
    required this.w,
    required this.size,
    required this.rotation,
  });

  final int slot;
  final RibbonKind kind;

  /// Вдоль ленты, 0…tile; поперёк, от начала полосы.
  final double u;
  final double w;
  final double size;

  /// Поворот на экране, радианы.
  final double rotation;
}

/// Все знаки одной плитки для экрана [v]: положение по ленте и поперёк (`w` от начала полосы), размер, поворот на экране.
List<RibbonSlot> ribbonSlots(RibbonViewport v) {
  final tile = ribbonTileLength(v);
  final band = ribbonBand(v);
  return [
    for (var slot = 0; slot < ribbonTileCount; slot++)
      RibbonSlot(
        slot: slot,
        kind: RibbonKind.values[slot],
        u: ribbonAlongOf(slot, tile),
        w: ribbonCrossFractionOf(slot) * band.extent,
        size: ribbonSizeOf(slot),
        rotation: ribbonRotationOf(slot),
      ),
  ];
}

/// Знак на экране в данный момент.
class PlacedIcon {
  const PlacedIcon({
    required this.slot,
    required this.kind,
    required this.x,
    required this.y,
    required this.size,
    required this.rotation,
    required this.opacity,
  });

  /// Номер в плитке (0…ribbonTileCount − 1).
  final int slot;
  final RibbonKind kind;

  /// Центр, pt от левого верхнего угла.
  final double x;
  final double y;
  final double size;

  /// Поворот, радианы.
  final double rotation;

  /// Прозрачность по высоте (0…[ribbonIconOpacity]).
  final double opacity;

  /// Центр знака на экране шириной [width] и непрозрачность не ниже половины: знак «виден» (так считают тесты и подбор длины).
  bool isVisibleOn(RibbonViewport v) =>
      x >= 0 &&
      x <= v.width &&
      y >= 0 &&
      y <= v.height &&
      opacity >= ribbonIconOpacity / 2 - 1e-12;
}

/// Все знаки ленты, которые могут быть видны через [seconds] секунд от начала (с запасом по краям: знак мог бы заходить на экран
/// только частью). Чистая функция: от размера и времени, без состояния. Через [ribbonPeriodSeconds] результат тот же, что в 0.
List<PlacedIcon> ribbonLayoutAt(RibbonViewport v, double seconds) {
  final tile = ribbonTileLength(v);
  final s = math.sin(_theta), c = math.cos(_theta);
  final coverage = v.width * s + v.height * c; // длина экрана вдоль движения
  final reserve = ribbonIconMaxSize; // запас, чтобы знак, лишь касающийся экрана, был в списке
  final shift = (ribbonSpeedPtPerSec * seconds) % tile;
  final out = <PlacedIcon>[];
  for (var slot = 0; slot < ribbonTileCount; slot++) {
    final base = (ribbonAlongOf(slot, tile) + shift) % tile;
    final w = ribbonCrossOf(v, slot);
    var u = base;
    while (u > -reserve) {
      u -= tile;
    }
    u += tile;
    for (; u <= coverage + reserve; u += tile) {
      final x = u * s + w * c;
      final y = u * c - w * s;
      out.add(
        PlacedIcon(
          slot: slot,
          kind: RibbonKind.values[slot],
          x: x,
          y: y,
          size: ribbonSizeOf(slot),
          rotation: ribbonRotationOf(slot),
          opacity: ribbonOpacityAt(y, v.height),
        ),
      );
    }
  }
  return out;
}
