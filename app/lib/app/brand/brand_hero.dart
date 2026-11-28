import 'package:flutter/material.dart';

import 'niysa_logo.dart';

/// Общий элемент заставки и входа: надпись уезжает с центра заставки на своё место над карточкой входа и меняет размер.
const String brandWordmarkHeroTag = 'niysa-wordmark';

/// Длительность переноса надписи и кривая (она же кривая полёта Hero).
const Duration brandWordmarkFlight = Duration(milliseconds: 500);
const Curve brandWordmarkCurve = Curves.easeInOutCubic;

/// Надпись как общий элемент: на заставке и на экране входа стоит один и тот же `Hero` с одним тегом.
class BrandWordmarkHero extends StatelessWidget {
  const BrandWordmarkHero({super.key, required this.width, this.child});

  final double width;

  /// Содержимое (на заставке — буквы с анимацией); по умолчанию обычная надпись.
  final Widget? child;

  @override
  Widget build(BuildContext context) => Hero(
    tag: brandWordmarkHeroTag,
    curve: brandWordmarkCurve,
    child: child ?? NiysaWordmark(width: width),
  );
}
