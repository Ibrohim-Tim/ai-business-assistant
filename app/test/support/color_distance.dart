import 'dart:math' as math;

import 'package:flutter/painting.dart';

// Цветовое расстояние CIE76 (ΔE) между двумя непрозрачными цветами: чем больше, тем заметнее разница на глаз (около 2 — едва
// заметно, 10 и больше — разные цвета). Нужно для соседних сегментов составной полосы: смежные оттенки должны различаться цветом,
// а не только яркостью. Яркость (контраст WCAG) считает `wcag.dart`.

double _lin(double c) =>
    c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _f(double t) =>
    t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;

/// Цвет в пространстве CIE L*a*b* (белая точка D65).
List<double> labOf(Color c) {
  final r = _lin(c.r), g = _lin(c.g), b = _lin(c.b);
  final x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047;
  final y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  final z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883;
  return [116 * _f(y) - 16, 500 * (_f(x) - _f(y)), 200 * (_f(y) - _f(z))];
}

double colorDistance(Color a, Color b) {
  final la = labOf(a), lb = labOf(b);
  return math.sqrt(
    math.pow(la[0] - lb[0], 2) +
        math.pow(la[1] - lb[1], 2) +
        math.pow(la[2] - lb[2], 2),
  );
}
