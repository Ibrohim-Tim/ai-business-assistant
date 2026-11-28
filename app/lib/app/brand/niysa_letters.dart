import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../brand.dart';
import '../theme.dart';
import 'niysa_paths.dart';

// Надпись «Niysa» по буквам: заставка поднимает их по очереди, логотип карточки проявляет по очереди, плашка над «ı» своя. Контуры
// исходного рисунка (`niysa_paths.dart`) делятся на пять групп по буквам: контуры, чьи границы по горизонтали пересекаются (буква и
// её просветы), собираются в один путь с правилом `evenOdd`, иначе просветы «a» и «y» залились бы.

/// Пять букв «N», «i», «y», «s», «a» (в единицах рисунка), общий габарит как у [niysaWordmarkWidth] × [niysaWordmarkHeight].
List<Path> niysaLetterPaths() => _letters ??= _split();

List<Path>? _letters;

List<Path> _split() {
  final source = niysaWordmarkLetters();
  final contours = <(Rect, Path)>[];
  for (final metric in source.computeMetrics()) {
    final path = metric.extractPath(0, metric.length);
    contours.add((path.getBounds(), path));
  }
  contours.sort((a, b) => a.$1.left.compareTo(b.$1.left));
  final groups = <(double, double, List<Path>)>[];
  for (final c in contours) {
    if (groups.isNotEmpty && c.$1.left < groups.last.$2) {
      final g = groups.last;
      groups[groups.length - 1] = (
        g.$1,
        math.max(g.$2, c.$1.right),
        g.$3..add(c.$2),
      );
    } else {
      groups.add((c.$1.left, c.$1.right, [c.$2]));
    }
  }
  return [
    for (final g in groups)
      (Path()..fillType = PathFillType.evenOdd)..also(g.$3),
  ];
}

extension on Path {
  void also(List<Path> parts) {
    for (final p in parts) {
      addPath(p, Offset.zero);
    }
  }
}

/// Надпись по буквам. [letterAlpha] и [letterRise] — по пять значений (прозрачность 0…1 и смещение вниз в единицах [width]-пикселей
/// до нужного места), [barScale] — масштаб плашки над «ı» (0 — нет), [barAlpha] — прозрачность плашки.
class NiysaLettersPainter extends CustomPainter {
  const NiysaLettersPainter({
    required this.letterAlpha,
    required this.letterRise,
    required this.barScale,
    this.barScaleXOnly = false,
    this.color = BrandColors.white,
    this.barColor = BrandColors.yellow,
  });

  final List<double> letterAlpha;
  final List<double> letterRise;
  final double barScale;

  /// Масштаб плашки только по X (появление карточки: плашка вырастает вдоль), а не по обеим осям.
  final bool barScaleXOnly;
  final Color color;
  final Color barColor;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / niysaWordmarkWidth;
    final letters = niysaLetterPaths();
    for (var i = 0; i < letters.length; i++) {
      final a = i < letterAlpha.length ? letterAlpha[i] : 1.0;
      if (a <= 0) continue;
      canvas.save();
      canvas.translate(0, i < letterRise.length ? letterRise[i] : 0);
      canvas.scale(k);
      canvas.drawPath(
        letters[i],
        Paint()..color = color.withValues(alpha: color.a * a),
      );
      canvas.restore();
    }
    if (barScale > 0) {
      canvas.save();
      canvas.scale(k);
      final bar = RRect.fromLTRBR(
        niysaWordmarkBarLeft,
        niysaWordmarkBarTop,
        niysaWordmarkBarLeft + niysaWordmarkBarWidth,
        niysaWordmarkBarTop + niysaWordmarkBarHeight,
        const Radius.circular(niysaWordmarkBarRadius),
      );
      final c = bar.center;
      canvas.translate(c.dx, c.dy);
      canvas.scale(barScale, barScaleXOnly ? 1 : barScale);
      canvas.translate(-c.dx, -c.dy);
      canvas.drawRRect(bar, Paint()..color = barColor);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(NiysaLettersPainter old) =>
      old.letterAlpha != letterAlpha ||
      old.letterRise != letterRise ||
      old.barScale != barScale ||
      old.barScaleXOnly != barScaleXOnly ||
      old.color != color ||
      old.barColor != barColor;
}

/// Надпись по буквам нужной ширины; в семантике одна подпись [appNameSpoken].
class NiysaLetters extends StatelessWidget {
  const NiysaLetters({
    super.key,
    required this.width,
    required this.letterAlpha,
    required this.letterRise,
    required this.barScale,
    this.barScaleXOnly = false,
    this.color = BrandColors.white,
  });

  final double width;
  final bool barScaleXOnly;
  final List<double> letterAlpha;
  final List<double> letterRise;
  final double barScale;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
    label: appNameSpoken,
    image: true,
    excludeSemantics: true,
    child: SizedBox(
      width: width,
      height: width * niysaWordmarkHeight / niysaWordmarkWidth,
      child: CustomPaint(
        painter: NiysaLettersPainter(
          letterAlpha: letterAlpha,
          letterRise: letterRise,
          barScale: barScale,
          barScaleXOnly: barScaleXOnly,
          color: color,
        ),
      ),
    ),
  );
}
