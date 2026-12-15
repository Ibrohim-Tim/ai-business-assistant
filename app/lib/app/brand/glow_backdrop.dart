import 'dart:math' as math;
import 'dart:ui';

import '../theme.dart';
import 'brand_motion.dart';

/// Один круг свечения: центр в долях ширины и высоты поверхности, диаметр в долях ширины, непрозрачность и цвет.
class GlowSpec {
  const GlowSpec(this.color, this.x, this.y, this.size, this.alpha);

  final Color color;
  final double x;
  final double y;
  final double size;
  final double alpha;
}

/// Композиция свечений 8Е, общая для экрана приветствия и карточки «Обзора»: оранжевое вверху справа, синее внизу слева, слабое
/// бирюзовое в середине. Числа из `brand_motion.dart`. Порядок рисования: бирюзовое, синее, оранжевое сверху (как в эталоне).
const List<GlowSpec> glowComposition = [
  GlowSpec(
    BrandColors.glowTeal,
    glowTealX,
    glowTealY,
    glowTealSize,
    glowTealAlpha,
  ),
  GlowSpec(
    BrandColors.glowBlue,
    glowBlueX,
    glowBlueY,
    glowBlueSize,
    glowBlueAlpha,
  ),
  GlowSpec(
    BrandColors.glowOrange,
    glowOrangeX,
    glowOrangeY,
    glowOrangeSize,
    glowOrangeAlpha,
  ),
];

/// Непрозрачность круга [spec] при усилении [gain] (1 — спокойное значение, при успехе [glowSuccessGain]); не выше 1.
double glowAlphaOf(GlowSpec spec, double gain) =>
    (spec.alpha * gain).clamp(0.0, 1.0);

/// Усиление свечений на доле [q] (0…1) вспышки успеха: от 1 до [glowSuccessGain].
double glowGainAt(double q) => 1 + (glowSuccessGain - 1) * q.clamp(0.0, 1.0);

/// Центр и радиус круга [spec] на поверхности [rect].
(Offset, double) glowGeometry(GlowSpec spec, Rect rect) => (
  Offset(rect.left + spec.x * rect.width, rect.top + spec.y * rect.height),
  spec.size * rect.width / 2,
);

/// Радиус, на котором градиент уже прозрачный: [glowFadeStop] расстояния от центра квадрата до угла (так считает `radial-gradient(circle)` эталона).
double glowFadeRadius(GlowSpec spec, Rect rect) =>
    spec.size * rect.width * math.sqrt1_2 * glowFadeStop;

/// Рисует свечения в прямоугольнике [rect] (обрезка по [rect] на вызывающем): те же доли для экрана 390 × 844 и карточки 276 × 156.
/// Радиальный градиент от цвета к прозрачному на [glowFadeStop] радиуса, без размытия-фильтра (он тяжёлый).
void paintGlows(
  Canvas canvas,
  Rect rect, {
  double gain = 1,
  List<GlowSpec> specs = glowComposition,
}) {
  for (final spec in specs) {
    final alpha = glowAlphaOf(spec, gain);
    if (alpha <= 0) continue;
    final (center, radius) = glowGeometry(spec, rect);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = Gradient.radial(
          center,
          glowFadeRadius(spec, rect),
          [
            spec.color.withValues(alpha: alpha),
            spec.color.withValues(alpha: 0),
          ],
          const [0, 1],
          TileMode.clamp,
        ),
    );
  }
}
