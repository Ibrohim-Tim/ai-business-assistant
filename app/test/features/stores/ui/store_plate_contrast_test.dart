import 'package:app/app/brand/brand_gradient.dart';
import 'package:app/app/brand/glow_backdrop.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/stores/ui/store_plate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/wcag.dart';

// Контраст плашки магазинов на градиенте и свечениях карточки «Обзора» (`glowComposition`, без урезания; подпись шапки и строки лежат на
// тёмном стекле `heroTileFill`, как плитки карточки: без стекла подпись закрытой плашки на этой композиции 3,89:1): закрытая (354 × 44) и открытая (354 × 270). Фон считается так же, как его рисуют
// градиент и `paintGlows`: без отрисовки, по сетке точек. Белый текст и названия не ниже 4,5:1, приглушённые закрытые магазины и
// статусы тоже, мятная «Готово» на фоне 4,5:1, значки и отметки (не текст) 3:1. Допустимые значения записаны здесь отдельно от кода.

const double _width = 354;

Color _bgAt(Offset p, Size size) {
  var c = brandGradientColorAt(brandGradient, p.dy / size.height);
  final rect = Offset.zero & size;
  for (final spec in glowComposition) {
    final (center, _) = glowGeometry(spec, rect);
    final radius = glowFadeRadius(spec, rect);
    final d = (p - center).distance;
    if (d >= radius) continue;
    c = Color.alphaBlend(
      spec.color.withValues(alpha: glowAlphaOf(spec, 1) * (1 - d / radius)),
      c,
    );
  }
  return c;
}

double _worst(
  Size size,
  Rect area,
  Color Function(Color bg) fg, {
  bool glass = false,
}) {
  var worst = double.infinity;
  for (var x = area.left; x <= area.right; x += area.width / 12) {
    for (var y = area.top; y <= area.bottom; y += area.height / 4) {
      var bg = _bgAt(Offset(x, y), size);
      if (glass) bg = Color.alphaBlend(BrandColors.heroTileFill, bg);
      final c = wcagContrast(Color.alphaBlend(fg(bg), bg), bg);
      if (c < worst) worst = c;
    }
  }
  return worst;
}

void main() {
  const closed = Size(_width, 44);
  const open = Size(_width, 270);

  group('закрытая плашка', () {
    test('подпись и шеврон (белые) на тёмном стекле шапки ≥ 4,5:1', () {
      expect(
        _worst(
          closed,
          const Rect.fromLTWH(14, 4, 326, 36),
          (_) => BrandColors.white,
          glass: true,
        ),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('открытая плашка', () {
    test('подпись в шапке на тёмном стекле ≥ 4,5:1', () {
      expect(
        _worst(
          open,
          const Rect.fromLTWH(14, 4, 326, 36),
          (_) => BrandColors.white,
          glass: true,
        ),
        greaterThanOrEqualTo(4.5),
      );
    });

    // строки: «Все магазины» и по строке на магазин на стекле; ряд 48 высотой, первая начинается под шапкой
    for (var i = 0; i < 5; i++) {
      final top = 48.0 + i * 50;
      test('строка ${i + 1}: название (белое) на стекле ≥ 4,5:1', () {
        expect(
          _worst(
            open,
            Rect.fromLTWH(12, top, 330, 44),
            (_) => BrandColors.white,
            glass: true,
          ),
          greaterThanOrEqualTo(4.5),
        );
      });
      test(
        'строка ${i + 1}: приглушённые название и статус закрытого магазина (α $storeMutedAlpha) ≥ 4,5:1',
        () {
          expect(
            _worst(
              open,
              Rect.fromLTWH(12, top, 330, 44),
              (_) => BrandColors.white.withValues(alpha: storeMutedAlpha),
              glass: true,
            ),
            greaterThanOrEqualTo(4.5),
          );
        },
      );
      test('строка ${i + 1}: контур и галочка отметки (не текст) ≥ 3:1', () {
        expect(
          _worst(
            open,
            Rect.fromLTWH(24, top + 10, 22, 22),
            (_) => BrandColors.white.withValues(alpha: storeMutedAlpha),
            glass: true,
          ),
          greaterThanOrEqualTo(3.0),
        );
        // галочка на белой заливке отметки
        expect(
          wcagContrast(BrandColors.gradientBottom, BrandColors.white),
          greaterThanOrEqualTo(3.0),
        );
      });
    }

    test('«Готово» (мятный) на тёмном стекле внизу плашки, где синее свечение ярче всего, ≥ 4,5:1', () {
      expect(
        _worst(
          open,
          const Rect.fromLTWH(140, 270 - 44, 74, 40),
          (_) => BrandColors.heroTrendUp,
          glass: true,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _worst(
          open,
          const Rect.fromLTWH(12, 270 - 44, 330, 40),
          (_) => BrandColors.heroTrendUp,
          glass: true,
        ),
        greaterThanOrEqualTo(4.5),
      );
    });
  });
}
