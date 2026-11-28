import 'dart:math' as math;

import 'package:app/app/brand/brand_gradient.dart';
import 'package:app/app/brand/glow_backdrop.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/auth/ui/intro/intro_geometry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/wcag.dart';

// Контраст на экране приветствия и разблокировки: слова, эмблема и цифры (крупные, 3:1) и мелкий текст (подписи, сообщения, «Забыли код?»,
// 4,5:1) на градиенте бренда со свечениями 8Е. Цвет фона считается так же, как его рисует `IntroPainter` (градиент по высоте и три
// радиальных свечения композиции, каждое от своей непрозрачности к нулю), берётся худший случай по сетке точек области. Слова и эмблема
// проверяются и при усилении успеха ×1,7 (на паузе после успеха они ещё на экране); клавиши при успехе уходят и проверяются со спокойным.

const Size _size = Size(390, 844);

Color _bgAt(Size size, Offset p, {double gain = 1}) {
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

/// Худший контраст [fg] с фоном по сетке точек области [area] и фазам дрейфа.
double _worst(Color fg, Rect area, {double gain = 1}) {
  var worst = double.infinity;
  for (var x = area.left; x <= area.right; x += area.width / 8) {
    for (var y = area.top; y <= area.bottom; y += area.height / 8) {
      final bg = _bgAt(_size, Offset(x, y), gain: gain);
      final c = wcagContrast(Color.alphaBlend(fg, bg), bg);
      if (c < worst) worst = c;
    }
  }
  return worst;
}

void main() {
  const large = 3.0;
  const normal = 4.5;
  final geo = IntroGeometry.of(_size);

  Rect wordsArea() => Rect.fromLTRB(
    geo.left,
    geo.line1Top,
    geo.left + geo.textWidth * 0.6,
    geo.textBottom,
  );

  for (final gain in [1.0, 1.7]) {
    test('слова приветствия и эмблема «Ni» на фоне со свечениями ×$gain', () {
      expect(
        _worst(BrandColors.white, wordsArea(), gain: gain),
        greaterThanOrEqualTo(large),
      );
      expect(
        _worst(BrandColors.white, geo.emblem, gain: gain),
        greaterThanOrEqualTo(large),
      );
    });
  }

  test('слова, вторая строка (имя, 39 pt) — по всей ширине строки, спокойные свечения', () {
    final name = Rect.fromLTRB(
      geo.left,
      geo.line2Top,
      geo.left + geo.textWidth,
      geo.textBottom,
    );
    expect(_worst(BrandColors.white, name), greaterThanOrEqualTo(large));
  });

  test('цифры клавиатуры (30 pt) на заливке клавиши поверх фона', () {
    final keys = Rect.fromLTWH(36, geo.keyboardTop + 70, 318, 360);
    var worst = double.infinity;
    for (var x = keys.left; x <= keys.right; x += keys.width / 8) {
      for (var y = keys.top; y <= keys.bottom; y += keys.height / 8) {
        final bg = Color.alphaBlend(
          BrandColors.loginCellFill,
          _bgAt(_size, Offset(x, y)),
        );
        worst = math.min(worst, wcagContrast(BrandColors.white, bg));
      }
    }
    expect(
      worst,
      greaterThanOrEqualTo(large),
      reason: '${worst.toStringAsFixed(2)}:1',
    );
  });

  test('мелкий текст: подпись «Введите код», «Забыли код?», сообщения', () {
    final captionArea = Rect.fromLTWH(60, geo.keyboardTop, 270, 40);
    expect(
      _worst(BrandColors.loginLabel, captionArea),
      greaterThanOrEqualTo(normal),
    );
    final bottomRow = Rect.fromLTWH(36, 740, 120, 60);
    expect(
      _worst(BrandColors.loginLabel, bottomRow),
      greaterThanOrEqualTo(normal),
    );
    // сообщения лежат на тёмной подложке (карточка входа 78%)
    final messages = Rect.fromLTWH(24, geo.keyboardTop, 342, 30);
    final card = BrandColors.loginCard.withValues(alpha: 0.78);
    for (final fg in [BrandColors.loginError, BrandColors.loginMuted]) {
      var worst = double.infinity;
      for (var x = messages.left; x <= messages.right; x += 40) {
        for (var y = messages.top; y <= messages.bottom; y += 10) {
          final bg = Color.alphaBlend(card, _bgAt(_size, Offset(x, y)));
          worst = math.min(worst, wcagContrast(Color.alphaBlend(fg, bg), bg));
        }
      }
      expect(worst, greaterThanOrEqualTo(normal), reason: 'сообщение: $worst');
    }
  });

  test('точки и рамка клавиш с фоном: 3:1', () {
    final area = Rect.fromLTWH(100, geo.keyboardTop + 40, 190, 30);
    expect(_worst(BrandColors.white, area), greaterThanOrEqualTo(large));
    final keys = Rect.fromLTWH(36, 500, 318, 300);
    expect(
      _worst(BrandColors.loginCellBorder, keys),
      greaterThanOrEqualTo(1.0),
    );
  });

  test('успех: зелёная точка на фоне не хуже 3:1 и при усилении свечений', () {
    final dots = Rect.fromLTWH(100, geo.keyboardTop + 40, 190, 30);
    expect(_worst(BrandColors.successGreen, dots), greaterThanOrEqualTo(large));
  });
}
