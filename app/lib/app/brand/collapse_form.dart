import 'dart:ui';

import '../theme.dart';
import 'brand_gradient.dart';
import 'brand_motion.dart';
import 'collapse_timeline.dart';
import 'glow_backdrop.dart';

/// Форма схлопывания на кадр: ОДИН рисунок для обоих владельцев (слой приветствия до передачи, карточка «Обзора» после): ореол
/// оранжевого свечения по краю (тень по контуру, `MaskFilter.blur`, один слой) под формой, сама форма (непрозрачный градиент бренда
/// и свечения фона в долях [rect], обрезка по скруглению [radius]) и кромка (обводка внутрь) поверх. [gain] — усиление свечений фона,
/// [edge] — интенсивность свечения по краю (`edgeIntensityAt`; 0 — ни ореола, ни кромки). [specs] — свечения фона (по умолчанию композиция
/// карточки «Обзора»); ореол и кромка от них не зависят. Эту же функцию вызывает плашка магазинов, поэтому свет движения у неё тот же.
void paintCollapseForm(
  Canvas canvas,
  Rect rect,
  double radius, {
  required double gain,
  required double edge,
  List<GlowSpec> specs = glowComposition,
}) {
  final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
  if (edge > 0) {
    final halo = haloAt(edge);
    canvas.drawRRect(
      rrect.inflate(halo.spread),
      Paint()
        ..color = BrandColors.glowOrange.withValues(alpha: halo.alpha)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, halo.blur / 2),
    );
  }
  canvas.save();
  canvas.clipRRect(rrect);
  canvas.drawRect(rect, Paint()..shader = brandGradient.createShader(rect));
  paintGlows(canvas, rect, gain: gain, specs: specs);
  canvas.restore();
  if (edge > 0) {
    canvas.drawRRect(
      rrect.deflate(collapseRimWidth / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = collapseRimWidth
        ..color = BrandColors.edgeRim.withValues(alpha: rimAlphaAt(edge)),
    );
  }
}
