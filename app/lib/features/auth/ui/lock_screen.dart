import 'package:flutter/material.dart';

import '../../../app/theme.dart';

/// Маршрут блокировки (`AuthLocked`). Сам экран разблокировки — приветствие, клавиатура и Face ID — рисует слой приветствия
/// (`IntroLayer`) над навигатором, поэтому маршрут держит только место: фон бренда под слоем, чтобы между снимками не мелькало
/// ничего чужого, и ничего не читается с экрана.
class LockScreen extends StatelessWidget {
  const LockScreen({super.key});

  @override
  Widget build(BuildContext context) => const ColoredBox(
    color: BrandColors.gradientBottom,
    child: SizedBox.expand(),
  );
}
