import 'dart:math' as math;
import 'dart:ui';

import 'brand_motion.dart';

// Схлопывание, вариант A (пружина), как чистая функция «кадр по времени»: без виджетов, часов и выделений на кадр, поэтому пружина,
// радиус, свечение по краю и усиление свечений фона проверяются обычными тестами. Рисуют кадр `IntroPainter` (пока форма во весь экран)
// и карточка «Обзора» (с SH; так её содержимое лежит поверх формы); все числа в `brand_motion.dart`.

double _ms(Duration d) => d.inMicroseconds / 1000;

/// Доля [t] между [start] и [start] + [duration], в пределах 0…1.
double phase(double t, Duration start, Duration duration) =>
    ((t - _ms(start)) / _ms(duration)).clamp(0.0, 1.0);

double _lerp(double a, double b, double t) => a + (b - a) * t;

/// Границы (миллисекунды от начала схлопывания).
abstract final class CollapseMoments {
  /// SH: старт пружины, всё остальное («Обзор», свечение по краю, возврат усиления) отсчитывается от него.
  static double get springStart => _ms(collapseSpringStart);

  /// Конец свечения по краю: огибающая доходит до нуля (1200 мс от SH); с этого момента форма рисуется обычным фоном карточки.
  static double get edgeEnd =>
      springStart + _ms(collapseEdgeHold) + _ms(collapseEdgeFade);

  /// Конец всего: набор цифр последней из четырёх плиток (её цифры стартуют на три шага позже других), плашка над «ı», свечение.
  static double get end => math.max(
    math.max(
      springStart +
          _ms(contentStart) +
          _ms(contentTileDelay) +
          3 * _ms(contentTileStep) +
          _ms(contentCountUp),
      springStart + _ms(contentBarStart) + _ms(contentBarDuration),
    ),
    edgeEnd,
  );
}

/// Пружина: доля пути p(t) от 0 к 1 на [ms] от старта пружины, p(t) = 1 − e^(−ζωx)(cos(ω_d x) + ζω / ω_d · sin(ω_d x)), x = t / 1000 с,
/// ω_d = ω √(1 − ζ²); до старта 0. С лёгким отскоком (максимум ≈ 1,046).
double springAt(
  double ms, {
  double damping = collapseSpringDamping,
  double omega = collapseSpringOmega,
}) {
  final x = ms / 1000;
  if (x <= 0) return 0;
  final wd = omega * math.sqrt(1 - damping * damping);
  return 1 -
      math.exp(-damping * omega * x) *
          (math.cos(wd * x) + damping * omega / wd * math.sin(wd * x));
}

/// Интенсивность свечения по краю на [ms] от старта пружины при доле пути [p]: огибающая × clamp(0,35 + 3,5·|1 − p|, 0, 1) × 1,8
/// (без верхнего ограничения; ограничивают формулы ореола и кромки). Вне 0…1200 мс от SH ровно 0.
double edgeIntensityAt(double ms, double p) {
  if (ms < 0) return 0;
  final env = (1 - (ms - _ms(collapseEdgeHold)) / _ms(collapseEdgeFade)).clamp(
    0.0,
    1.0,
  );
  final shape = (collapseEdgeBase + collapseEdgeSlope * (1 - p).abs()).clamp(
    0.0,
    1.0,
  );
  return env * shape * collapseEdgeStrength;
}

/// Ореол (тень под формой): alpha, радиус размытия и распространение при интенсивности [inten].
({double alpha, double blur, double spread}) haloAt(double inten) => (
  alpha: collapseHaloAlpha * math.min(1, inten),
  blur: collapseHaloBlur + collapseHaloBlurGain * inten,
  spread: collapseHaloSpread + collapseHaloSpreadGain * inten,
);

/// Прозрачность кромки (обводка [collapseRimWidth] внутрь) при интенсивности [inten].
double rimAlphaAt(double inten) => collapseRimAlpha * math.min(1, inten);

/// Один кадр схлопывания. Поля, которых в этот момент нет, нулевые.
class CollapseFrame {
  /// Форма (от всего экрана к карточке) и её радиус: max(6, lerp(44 → 22, p)), не выше min(ширина, высота) / 2.
  Rect background = Rect.zero;
  double backgroundRadius = 0;

  /// Доля пути пружины, 0 до SH, максимум ≈ 1,046.
  double p = 0;

  /// Идёт ли пружина (с SH): с этого момента форму рисует карточка «Обзора», раньше слой приветствия.
  bool blooming = false;

  /// Заливка формы непрозрачна на каждом кадре (светлый фон «Обзора» виден только за её границей).
  double fillAlpha = 1;

  /// Интенсивность оранжевого свечения по краю (см. [edgeIntensityAt]); 0 до SH и после SH + 1200 мс.
  double edge = 0;

  /// Доля возврата усиления свечений фона (1,7 → 1): 0 до SH, потом 1 − (1 − u)³ за [collapseGlowReturn]. Усиление кадра:
  /// `start + (1 − start) × glowDecay`.
  double glowDecay = 0;

  /// Слова: подъём (pt, вверх) и прозрачность; эмблема: масштаб и прозрачность.
  double wordsRise = 0;
  double wordsAlpha = 1;
  double badgeScale = 1;
  double badgeAlpha = 1;

  /// Секунды от SH (меньше нуля — пружины ещё нет) и от старта плашки над «ı» (меньше нуля — её ещё нет).
  double openSeconds = -1;
  double barSeconds = -1;

  /// Момент кадра, мс от начала схлопывания.
  double ms = 0;

  bool get isDone => ms >= CollapseMoments.end;

  /// Возвращает кадр к начальному (до первого кадра схлопывания): иначе кадр прошлого схлопывания (или пустой прямоугольник) мог бы
  /// нарисоваться раньше, чем слой посчитает первый кадр нового.
  void reset() {
    background = Rect.zero;
    backgroundRadius = 0;
    p = 0;
    blooming = false;
    fillAlpha = 1;
    edge = 0;
    glowDecay = 0;
    wordsRise = 0;
    wordsAlpha = 1;
    badgeScale = 1;
    badgeAlpha = 1;
    openSeconds = -1;
    barSeconds = -1;
    ms = 0;
  }
}

/// Шкала схлопывания для экрана [screen] и карточки [card] (в координатах слоя; размеры карточки берут у `HeroStage`).
class CollapseTimeline {
  CollapseTimeline({
    required this.screen,
    required this.card,
    this.screenRadius = collapseScreenRadius,
  });

  final Rect screen;
  final Rect card;
  final double screenRadius;

  /// Кадр на момент [ms] (миллисекунды от начала схлопывания). Заполняет [out].
  void frameAt(double ms, CollapseFrame out) {
    final words = phase(ms, Duration.zero, collapseWordsUp);
    final badge = phase(ms, Duration.zero, collapseBadgeOut);
    final sh = CollapseMoments.springStart;
    final t = ms - sh;
    final p = springAt(t);
    out
      ..ms = ms
      ..p = p
      ..wordsRise = collapseWordsRise * words
      ..wordsAlpha = 1 - words
      ..badgeScale = 1 - collapseBadgeShrink * badge
      ..badgeAlpha = 1 - badge
      ..blooming = t >= 0
      ..fillAlpha = 1
      ..openSeconds = t / 1000
      ..edge = edgeIntensityAt(t, p)
      ..barSeconds = (t - _ms(contentBarStart)) >= 0
          ? (t - _ms(contentBarStart)) / 1000
          : -1;
    final u = (t / _ms(collapseGlowReturn)).clamp(0.0, 1.0);
    out.glowDecay = 1 - math.pow(1 - u, 3).toDouble();
    final rect = Rect.fromLTWH(
      _lerp(screen.left, card.left, p),
      _lerp(screen.top, card.top, p),
      math.max(0, _lerp(screen.width, card.width, p)),
      math.max(0, _lerp(screen.height, card.height, p)),
    );
    out.background = rect;
    final radius = math.max(
      collapseMinRadius,
      _lerp(screenRadius, collapseCardRadius, p.clamp(0.0, 1.0)),
    );
    // потолок min(ширина, высота) / 2 на каждом кадре
    out.backgroundRadius = math.min(radius, rect.shortestSide / 2);
  }
}
