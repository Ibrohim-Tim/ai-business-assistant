import 'package:flutter/material.dart';

import '../theme.dart';

/// Доли высоты, на которых стоят цвета градиента фирменного фона: верх, 42% высоты, низ.
const List<double> brandGradientStops = [0, 0.42, 1];

/// Градиент фирменного фона сверху вниз: [BrandColors.gradientTop] → [BrandColors.gradientMid] → [BrandColors.gradientBottom].
const LinearGradient brandGradient = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [
    BrandColors.gradientTop,
    BrandColors.gradientMid,
    BrandColors.gradientBottom,
  ],
  stops: brandGradientStops,
);

/// Цвет вертикального градиента [g] на доле высоты [t] (0 — верх, 1 — низ). Нужен ленте знаков: полосы затухания у краёв берут
/// цвет фона из того же градиента, что и сам фон, поэтому шва между ними нет.
Color brandGradientColorAt(LinearGradient g, double t) {
  final stops =
      g.stops ??
      [for (var i = 0; i < g.colors.length; i++) i / (g.colors.length - 1)];
  final x = t.clamp(0.0, 1.0);
  for (var i = 1; i < stops.length; i++) {
    if (x <= stops[i]) {
      final span = stops[i] - stops[i - 1];
      final f = span <= 0 ? 1.0 : (x - stops[i - 1]) / span;
      return Color.lerp(g.colors[i - 1], g.colors[i], f)!;
    }
  }
  return g.colors.last;
}
