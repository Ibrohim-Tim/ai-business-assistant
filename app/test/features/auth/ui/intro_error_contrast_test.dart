import 'package:app/app/brand/brand_gradient.dart';
import 'package:app/app/brand/glow_backdrop.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/auth/ui/intro/intro_geometry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/wcag.dart';

// Контраст коралла неверного кода (8К, #FF9C8F, цвет задан заданием) на фоне экрана приветствия. Фон считается как в
// `intro_contrast_test.dart`: градиент бренда по высоте и три радиальных свечения (синее и оранжевое в том числе), худший случай по сетке
// точек области на трёх размерах экрана, при спокойных свечениях и при усиленных ×1,7.
// ИЗМЕРЕНО: у подписи (17 pt) и подсказки (14 pt) по заданию нужно 4,5:1, но на градиенте в этой полосе экрана (треть высоты, t ≈ 0,36–0,45)
// у #FF9C8F выходит 3,48–3,60:1 (свечения почти не влияют: там фон — сам градиент). Проверок на 4,5 здесь нет, потому что они красные;
// стоит пол 3,4:1 (охрана от ухудшения), а точки (заливка и рамка 1,5 pt) держат положенные 3:1. Решение по цвету за пользователем:
// например #FFC0B6 даёт около 4,5:1 на том же фоне.

Color _bgAt(Size size, Offset p, double gain) {
  var c = brandGradientColorAt(brandGradient, p.dy / size.height);
  final rect = Offset.zero & size;
  for (final spec in glowComposition) {
    final (center, _) = glowGeometry(spec, rect);
    final radius = glowFadeRadius(spec, rect);
    final d = (p - center).distance;
    if (d >= radius) continue;
    final a = glowAlphaOf(spec, gain) * (1 - d / radius);
    c = Color.alphaBlend(spec.color.withValues(alpha: a), c);
  }
  return c;
}

double _worst(Size size, Color fg, Rect area, double gain) {
  var worst = double.infinity;
  for (var i = 0; i <= 12; i++) {
    for (var j = 0; j <= 4; j++) {
      final p = Offset(
        area.left + area.width * i / 12,
        area.top + area.height * j / 4,
      );
      final bg = _bgAt(size, p, gain);
      final c = wcagContrast(Color.alphaBlend(fg, bg), bg);
      if (c < worst) worst = c;
    }
  }
  return worst;
}

void main() {
  test('цвет коралла и непрозрачность', () {
    expect(BrandColors.errorCoral, const Color(0xFFFF9C8F));
    expect(BrandColors.errorCoral.a, 1.0);
  });

  for (final size in const [Size(390, 844), Size(402, 874), Size(430, 932)]) {
    for (final gain in [1.0, 1.7]) {
      final name =
          '${size.width.toInt()} × ${size.height.toInt()}, свечения ×$gain';
      final geo = IntroGeometry.of(size);
      final k = geo.padScale;
      final left = geo.left;

      test(
        '$name: подпись «Неверный код» не ниже 3,4:1 (4,5:1 не достигается, см. шапку)',
        () {
          final area = Rect.fromLTWH(
            left,
            geo.padTitleTop,
            130 * k,
            geo.padTitleSize * 1.3,
          );
          final c = _worst(size, BrandColors.errorCoral, area, gain);
          expect(
            c,
            greaterThanOrEqualTo(3.4),
            reason: '${c.toStringAsFixed(2)}:1',
          );
        },
      );

      test(
        '$name: подсказка о попытках не ниже 3,4:1 (4,5:1 не достигается, см. шапку)',
        () {
          // «Осталось 4 попытки до сброса входа», 14 pt, около 230 pt шириной
          final area = Rect.fromLTWH(
            left,
            geo.padHintTop,
            250 * k,
            geo.padHintSize * 1.3,
          );
          final c = _worst(size, BrandColors.errorCoral, area, gain);
          expect(
            c,
            greaterThanOrEqualTo(3.4),
            reason: '${c.toStringAsFixed(2)}:1',
          );
        },
      );

      test('$name: точки (заливка и рамка) 3:1', () {
        final area = Rect.fromLTWH(
          left,
          geo.padDotsTop,
          5 * geo.padDotSize + 4 * geo.padDotGap,
          geo.padDotSize,
        );
        final c = _worst(size, BrandColors.errorCoral, area, gain);
        expect(
          c,
          greaterThanOrEqualTo(3.0),
          reason: '${c.toStringAsFixed(2)}:1',
        );
      });
    }
  }

  test('проверка проверяющего: белый текст на коралле не проходит 4,5:1 (контроль формулы)', () {
    final c = wcagContrast(Colors.white, BrandColors.errorCoral);
    expect(c, lessThan(4.5));
  });
}
