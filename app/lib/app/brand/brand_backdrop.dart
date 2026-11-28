import 'package:flutter/material.dart';

import 'brand_gradient.dart';
import 'drifting_icons_background.dart';

export 'brand_gradient.dart' show brandGradient, brandGradientStops;

/// Фирменный фон на весь экран: градиент и поверх него лента знаков. Одинаков в светлой и тёмной теме; в семантике его нет.
/// Целиком константа: перестроения от клавиатуры и от смены темы ему не нужны (ни градиент, ни лента от них не зависят).
class BrandBackdrop extends StatelessWidget {
  const BrandBackdrop({super.key});

  @override
  Widget build(BuildContext context) => const Stack(
    fit: StackFit.expand,
    children: [
      DecoratedBox(decoration: BoxDecoration(gradient: brandGradient)),
      DriftingIconsBackground(),
    ],
  );
}
