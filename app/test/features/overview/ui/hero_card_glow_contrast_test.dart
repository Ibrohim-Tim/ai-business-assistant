import 'package:app/app/brand/brand_gradient.dart';
import 'package:app/app/brand/glow_backdrop.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/overview/ui/hero_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/wcag.dart';

// Контраст карточки «Обзора» со свечениями 8Е (оранжевое вверху справа, синее внизу слева, бирюзовое в середине) на размере эталона
// 276 × 156. Цвет фона считается так же, как его рисуют `paintGlows` и градиент: без отрисовки, по сетке точек. Усиление ×1,7 бывает
// на первых кадрах расцвета (оно плавно уходит к 1; текст карточки начинает проявляться на +450 мс расцвета, когда усиление уже
// ≈ 1,35, и полностью виден после расцвета при 1), поэтому плитки проверены при ×1, ×1,35 и ×1,7, а название и дата, которые лежат
// прямо на фоне: название при ×1 и ×1,35 (на проявлении текста), дата при ×1 (она проявляется последней; в покое прозрачность 1,0). Мелкий текст 4,5:1, логотип 3:1.

const Size _card = Size(276, 156);

Color _bgAt(Offset p, double gain) {
  var c = brandGradientColorAt(brandGradient, p.dy / _card.height);
  final rect = Offset.zero & _card;
  for (final spec in glowComposition) {
    final (center, _) = glowGeometry(spec, rect);
    final radius = glowFadeRadius(spec, rect);
    final d = (p - center).distance;
    if (d >= radius) continue;
    c = Color.alphaBlend(
      spec.color.withValues(alpha: glowAlphaOf(spec, gain) * (1 - d / radius)),
      c,
    );
  }
  return c;
}

double _worst(
  Rect area,
  Color Function(Color bg) fg,
  double gain, {
  bool glass = false,
}) {
  var worst = double.infinity;
  for (var x = area.left; x <= area.right; x += area.width / 10) {
    for (var y = area.top; y <= area.bottom; y += area.height / 4) {
      var bg = _bgAt(Offset(x, y), gain);
      if (glass) bg = Color.alphaBlend(BrandColors.heroTileFill, bg);
      final text = fg(bg);
      final c = wcagContrast(Color.alphaBlend(text, bg), bg);
      if (c < worst) worst = c;
    }
  }
  return worst;
}

void main() {
  for (final gain in [1.0, 1.35, 1.7]) {
    group('свечения ×$gain', () {
      if (gain <= 1.35) {
        test('название и логотип прямо на фоне: белый ≥ 4,5:1', () {
          final title = Rect.fromLTWH(14, 12, 180, 20);
          final logo = Rect.fromLTWH(_card.width - 14 - 60, 10, 60, 22);
          expect(
            _worst(title, (_) => BrandColors.white, gain),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            _worst(logo, (_) => BrandColors.white, gain),
            greaterThanOrEqualTo(3.0),
          );
        });
      }

      if (gain <= 1) {
        test('дата «Данные на …» на фоне ≥ 4,5:1', () {
          final date = Rect.fromLTWH(14, 30, 140, 14);
          expect(
            _worst(
              date,
              (_) => BrandColors.white.withValues(alpha: heroDateAlpha),
              gain,
            ),
            greaterThanOrEqualTo(4.5),
          );
        });
      }

      for (final (name, tile) in [
        ('левая верхняя', Rect.fromLTWH(12, 46, 124, 44)),
        ('правая верхняя (под оранжевым)', Rect.fromLTWH(140, 46, 124, 44)),
        ('левая нижняя (над синим)', Rect.fromLTWH(12, 98, 124, 44)),
        ('правая нижняя', Rect.fromLTWH(140, 98, 124, 44)),
      ]) {
        test(
          'плитка $name: значение ≥ 4,5:1, подпись ≥ 4,5:1 на заливке плитки',
          () {
            expect(
              _worst(tile, (_) => BrandColors.white, gain, glass: true),
              greaterThanOrEqualTo(4.5),
              reason: 'значение',
            );
            expect(
              _worst(
                tile,
                (_) => BrandColors.white.withValues(alpha: heroCaptionAlpha),
                gain,
                glass: true,
              ),
              greaterThanOrEqualTo(4.5),
              reason: 'подпись',
            );
          },
        );
      }
    });
  }
}
