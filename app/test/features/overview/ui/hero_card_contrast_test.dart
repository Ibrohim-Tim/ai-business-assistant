import 'package:app/app/brand/brand_gradient.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/overview/ui/hero_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/wcag.dart';

// Контраст карточки компании на самом светлом и самом тёмном месте градиента (в любой теме карточка одна и та же): обычный текст
// не ниже 4,5:1, значки и полоски (не текст) не ниже 3:1. Пары считаются по цветам, без отрисовки; допустимые значения записаны
// здесь отдельно от кода карточки.

Color over(Color fg, Color bg) => Color.alphaBlend(fg, bg);

final Color lightest = BrandColors.gradientTop;
final Color darkest = BrandColors.gradientBottom;

/// Заливка плитки на градиенте [bg].
Color glass(Color bg) => over(BrandColors.heroTileFill, bg);

void main() {
  test('самое светлое место градиента — верх, самое тёмное — низ', () {
    final stops = brandGradient.colors;
    final lum = [for (final c in stops) c.computeLuminance()];
    expect(lum.first, greaterThan(lum[1]));
    expect(lum[1], greaterThan(lum.last));
  });

  for (final (name, bg) in [('светлое', lightest), ('тёмное', darkest)]) {
    group('$name место градиента', () {
      test('название на градиенте: белый ≥ 4,5:1', () {
        expect(wcagContrast(BrandColors.white, bg), greaterThanOrEqualTo(4.5));
      });

      test('дата («Данные на …», α $heroDateAlpha) на градиенте ≥ 4,5:1', () {
        final shown = over(
          BrandColors.white.withValues(alpha: heroDateAlpha),
          bg,
        );
        expect(wcagContrast(shown, bg), greaterThanOrEqualTo(4.5));
      });

      test('значение плитки (белый) на заливке плитки ≥ 4,5:1', () {
        expect(
          wcagContrast(BrandColors.white, glass(bg)),
          greaterThanOrEqualTo(4.5),
        );
      });

      test(
        'подпись плитки (α $heroCaptionAlpha) на заливке плитки ≥ 4,5:1',
        () {
          final tile = glass(bg);
          final shown = over(
            BrandColors.white.withValues(alpha: heroCaptionAlpha),
            tile,
          );
          expect(wcagContrast(shown, tile), greaterThanOrEqualTo(4.5));
        },
      );

      test(
        'рост (мятный) и снижение (коралловый) на заливке плитки ≥ 4,5:1',
        () {
          final tile = glass(bg);
          expect(
            wcagContrast(BrandColors.heroTrendUp, tile),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            wcagContrast(BrandColors.heroTrendDown, tile),
            greaterThanOrEqualTo(4.5),
          );
        },
      );

      test(
        'без изменений (белый α $heroCaptionAlpha) на заливке плитки ≥ 4,5:1',
        () {
          final tile = glass(bg);
          final shown = over(
            BrandColors.white.withValues(alpha: heroCaptionAlpha),
            tile,
          );
          expect(wcagContrast(shown, tile), greaterThanOrEqualTo(4.5));
        },
      );

      test(
        'полоски внимания (янтарь) и тревоги (коралл) на заливке плитки ≥ 3:1',
        () {
          final tile = glass(bg);
          expect(
            wcagContrast(BrandColors.yellow, tile),
            greaterThanOrEqualTo(3),
          );
          expect(
            wcagContrast(BrandColors.heroAlertStripe, tile),
            greaterThanOrEqualTo(3),
          );
        },
      );
    });
  }

  test('заливка плитки заметно отличается от градиента (плитка видна)', () {
    expect(wcagContrast(glass(lightest), lightest), greaterThan(1.3));
    expect(wcagContrast(glass(darkest), darkest), greaterThan(1.2));
  });
}
