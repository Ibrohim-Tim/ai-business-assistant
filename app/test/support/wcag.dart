import 'dart:math' as math;

import 'package:flutter/painting.dart' show Color;

// Контраст по WCAG 2.x: считается по цветам, без отрисовки. Общая функция для `theme_contrast_test.dart` (пары палитры) и
// для расчёта контраста подписей вкладок (`integration_test/support/nav_contrast.dart`). Сама функция проверена на
// известных значениях в `test/integration_support/nav_contrast_test.dart`.

double _channel(double c) =>
    c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color c) =>
    0.2126 * _channel(c.r) + 0.7152 * _channel(c.g) + 0.0722 * _channel(c.b);

/// Отношение контраста двух непрозрачных цветов, от 1 до 21; порядок аргументов не важен.
double wcagContrast(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  final hi = math.max(la, lb), lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}
