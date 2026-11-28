import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/brand/glow_backdrop.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/auth/ui/intro/intro_geometry.dart';
import 'package:flutter/animation.dart' show Cubic;
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/roboto.dart';

// Числа эталона 8Е (`~/Desktop/app_screens/intro_8E/SPEC.md`), записанные отдельно от кода: константы, геометрия долями экрана,
// появление эмблемы и букв, подгонка длинного имени, композиция свечений.

const _sizes = [Size(320, 568), Size(375, 667), Size(390, 844), Size(430, 932)];

void main() {
  setUpAll(loadRoboto);

  group('константы эталона', () {
    test('эмблема: 68 pt, слева 31, сверху 109, скругление 20, рамка 1,3 pt белая 38%, заливка белая 8%', () {
      expect(introRefWidth, 390);
      expect(introRefHeight, 844);
      expect(emblemSize, 68);
      expect(emblemLeft, 31);
      expect(emblemTop, 109);
      expect(emblemRadius, 20);
      expect(emblemBorderWidth, 1.3);
      expect(emblemBorderAlpha, 0.38);
      expect(emblemFillAlpha, 0.08);
    });

    test('появление эмблемы: 700 мс, масштаб с 0,55, размытие 5 pt, кривая (.34, 1.56, .64, 1)', () {
      expect(emblemInDuration.inMilliseconds, 700);
      expect(emblemScaleFrom, 0.55);
      expect(emblemBlurFrom, 5);
      expect(emblemScaleCurve, const Cubic(0.34, 1.56, 0.64, 1));
    });

    test('приветствие: слева 31, строка 1 сверху 192 размером 22, имя 39, высоты 1,3 и 1,15', () {
      expect(greetingLeft, 31);
      expect(greetingLine1Top, 192);
      expect(greetingLine1Size, 22);
      expect(greetingLine2Size, 39);
      expect(greetingLine1Height, 1.3);
      expect(greetingLine2Height, 1.15);
    });

    test('буквы: 650 мс, подъём 18, размытие 7; строка 1 с 350 мс шагом 34, строка 2 с 550 мс шагом 40', () {
      expect(greetingLetterDuration.inMilliseconds, 650);
      expect(greetingLetterRise, 18);
      expect(greetingLetterBlur, 7);
      expect(greetingLine1Delay.inMilliseconds, 350);
      expect(greetingLine1Step.inMilliseconds, 34);
      expect(greetingLine2Delay.inMilliseconds, 550);
      expect(greetingLine2Step.inMilliseconds, 40);
      expect(reducedMotionFade.inMilliseconds, 200);
    });

    test('свечения: оранжевое, синее, бирюзовое; доли, диаметры, непрозрачность, остановка градиента 68%', () {
      expect(
        [glowOrangeX, glowOrangeY, glowOrangeSize, glowOrangeAlpha],
        [0.88, 0.20, 0.95, 0.55],
      );
      expect(
        [glowBlueX, glowBlueY, glowBlueSize, glowBlueAlpha],
        [0.10, 0.74, 1.15, 0.60],
      );
      expect(
        [glowTealX, glowTealY, glowTealSize, glowTealAlpha],
        [0.60, 0.55, 0.60, 0.20],
      );
      expect(glowFadeStop, 0.68);
      expect(glowSuccessGain, 1.7);
      expect(successGlowDuration.inMilliseconds, 700);
      expect(BrandColors.glowOrange, const Color(0xFFE9803A));
      expect(BrandColors.glowBlue, const Color(0xFF2AA9E0));
      expect(BrandColors.glowTeal, const Color(0xFF1AA3A8));
    });
  });

  group('геометрия долями экрана', () {
    test('на эталонном экране 390 × 844 числа совпадают с эталоном', () {
      final g = IntroGeometry.of(const Size(390, 844));
      expect(g.emblem, const Rect.fromLTWH(31, 109, 68, 68));
      expect(g.emblemCorner, 20);
      expect(g.left, 31);
      expect(g.line1Top, 192);
      expect(g.line1Size, 22);
      expect(g.line2Size, 39);
      expect(g.line2Top, closeTo(192 + 1.3 * 22, 1e-9));
      expect(g.textWidth, 390 - 62);
      // нижний край слов: 192 + 28,6 + 39 × 1,15 = 265,45
      expect(g.textBottom, closeTo(265.45, 0.01));
    });

    test('слева и сверху доли ширины и высоты, размеры по меньшей доле', () {
      for (final size in _sizes) {
        final g = IntroGeometry.of(size);
        final kx = size.width / 390;
        final ky = size.height / 844;
        final k = kx < ky ? kx : ky;
        expect(g.left, closeTo(31 * kx, 1e-9), reason: '$size');
        expect(g.emblem.left, closeTo(31 * kx, 1e-9), reason: '$size');
        expect(g.emblem.top, closeTo(109 * ky, 1e-9), reason: '$size');
        expect(g.emblem.width, closeTo(68 * k, 1e-9), reason: '$size');
        expect(g.line1Top, closeTo(192 * ky, 1e-9), reason: '$size');
        expect(g.line1Size, closeTo(22 * k, 1e-9), reason: '$size');
        expect(g.line2Size, closeTo(39 * k, 1e-9), reason: '$size');
      }
    });

    test('эмблема сверху ≈ 13% высоты и не выше безопасной зоны', () {
      final g = IntroGeometry.of(const Size(390, 844));
      expect(g.emblem.top / 844, closeTo(0.129, 0.001));
      final low = IntroGeometry.of(const Size(320, 568), safeTop: 120);
      expect(low.emblem.top, greaterThan(120));
    });

    test('клавиатура начинается ниже слов с зазором 12 × масштаб, а эмблема выше слов', () {
      for (final size in _sizes) {
        final g = IntroGeometry.of(size, textScale: 1.3, line2Lines: 2);
        expect(g.emblem.bottom, lessThanOrEqualTo(g.line1Top), reason: '$size');
        expect(
          g.keyboardTop,
          closeTo(g.textBottom + 12 * g.scale, 1e-9),
          reason: '$size',
        );
        expect(g.keyboardTop, lessThan(size.height * 0.6), reason: '$size');
      }
    });

    test('крупный шрифт и две строки имени сдвигают низ слов', () {
      final base = IntroGeometry.of(const Size(390, 844));
      final big = IntroGeometry.of(const Size(390, 844), textScale: 1.3);
      final two = IntroGeometry.of(const Size(390, 844), line2Lines: 2);
      expect(big.textBottom, greaterThan(base.textBottom));
      expect(big.line2Top, closeTo(192 + 1.3 * 22 * 1.3, 1e-9));
      expect(big.textBottom, closeTo(big.line2Top + 39 * 1.15 * 1.3, 1e-9));
      expect(two.textBottom - base.textBottom, closeTo(39 * 1.15, 1e-9));
    });
  });

  group('блок кода (8К)', () {
    test('верх блока долей высоты сверху: подпись 302, точки 333, подсказка 360, клавиши 414 из 844; клавиша 70, зазоры 20 и 12', () {
      final g = IntroGeometry.of(const Size(390, 844));
      expect(g.padTitleTop, closeTo(302, 1e-9));
      expect(g.padDotsTop, closeTo(333, 1e-9));
      expect(g.padHintTop, closeTo(360, 1e-9));
      expect(g.padKeysTop, closeTo(414, 1e-9));
      expect(g.padKeySize, closeTo(70, 1e-9));
      expect(g.padKeyGapX, closeTo(20, 1e-9), reason: 'шаг по горизонтали 90');
      expect(g.padKeyGapY, closeTo(12, 1e-9), reason: 'шаг по вертикали 82');
      expect(g.padDotSize, closeTo(18, 1e-9));
      expect(g.padDotGap, closeTo(13, 1e-9));
      expect(g.padTitleSize, closeTo(17, 1e-9));
      expect(g.padHintSize, closeTo(14, 1e-9));
      // нижний край 414 + 4 × 70 + 3 × 12 = 730
      expect(g.padKeysBottom, closeTo(730, 1e-9));
      // блок клавиш по центру ширины: слева (390 − 250) / 2 = 70
      expect((390 - (3 * 70 + 2 * 20)) / 2, 70);
    });

    test(
      'на 402 × 874 верх долей высоты, размеры по меньшей доле, клавиша ≈ 72',
      () {
        final g = IntroGeometry.of(const Size(402, 874));
        expect(g.padTitleTop, closeTo(302 / 844 * 874, 1e-9));
        final k = 402 / 390;
        expect(g.padKeySize, closeTo(70 * k, 1e-9));
        expect(g.padKeySize, inInclusiveRange(72, 73));
        expect(g.padScale, closeTo(k, 1e-9));
        expect(g.padKeysTop, closeTo(g.padTitleTop + 112 * k, 1e-9));
        expect(
          g.padHintTop,
          greaterThan(g.padDotsTop + g.padDotSize),
          reason: 'подсказка ниже точек',
        );
        expect(
          g.padHintTop + g.padHintSize,
          lessThan(g.padKeysTop),
          reason: 'и выше клавиш',
        );
      },
    );

    test('слова, не влезающие над блоком, сдвигают его вниз: он не заезжает на текст', () {
      final g = IntroGeometry.of(
        const Size(320, 568),
        textScale: 1.3,
        line2Lines: 2,
      );
      expect(g.padTitleTop, greaterThanOrEqualTo(g.keyboardTop));
      expect(
        g.padTitleTop,
        greaterThan(302 / 844 * 568),
        reason: 'выше доли высоты не бывает, но может быть ниже',
      );
      expect(g.padTitleTop, closeTo(g.keyboardTop, 1e-9));
    });

    test('граница полного размера: комнаты ровно на полный блок хватает, зазор 12; на pt меньше сжимается', () {
      // 390 × 844: верх блока 302, полный блок 428, отступ снизу 8: комната = 844 − safeBottom − 8 − 302
      final full = IntroGeometry.of(const Size(390, 844), safeBottom: 106);
      expect(full.padKeyGapY, closeTo(12, 1e-9), reason: 'комната 428');
      final roomy = IntroGeometry.of(const Size(390, 844), safeBottom: 100);
      expect(
        roomy.padKeyGapY,
        closeTo(12, 1e-9),
        reason: 'комната 434: зазор полный, не растёт',
      );
      final tight = IntroGeometry.of(const Size(390, 844), safeBottom: 107);
      expect(
        tight.padKeyGapY,
        closeTo((427 - 392) / 3, 1e-9),
        reason: 'комната 427',
      );
      expect(tight.padKeySize, closeTo(70, 1e-9));
    });

    test('не помещается: сначала сжимается вертикальный зазор, клавиши полного размера; потом клавиши', () {
      // зазор 12 → до 4 при k = 0,673: хватает сжатия на ≈ 16 pt
      final base = IntroGeometry.of(const Size(320, 568));
      final k = base.scale;
      expect(
        base.padKeyGapY,
        closeTo(12 * k, 1e-9),
        reason: 'пока помещается, зазор полный',
      );
      final need = base.padKeysBottom;
      // отнимем 8 pt комнаты: сожмётся только зазор
      final tight = IntroGeometry.of(
        const Size(320, 568),
        safeBottom: 568 - need - 8 + 8,
      );
      expect(tight.padKeyGapY, lessThan(12 * k));
      expect(tight.padKeyGapY, greaterThanOrEqualTo(4 * k - 1e-9));
      expect(
        tight.padKeySize,
        closeTo(70 * k, 1e-9),
        reason: 'клавиши ещё полного размера',
      );
      expect(
        tight.padKeysBottom,
        closeTo(need - 8, 1e-6),
        reason: 'ровно до безопасной зоны с отступом 8',
      );
      // ещё теснее: зазор на минимуме, сжимаются клавиши
      final tighter = IntroGeometry.of(const Size(320, 568), safeBottom: 120);
      expect(tighter.padKeyGapY, closeTo(4 * tighter.padScale, 1e-9));
      expect(tighter.padKeySize, lessThan(70 * k));
      expect(tighter.padKeysBottom, lessThanOrEqualTo(568 - 120 - 8 + 1e-6));
      expect(tighter.padKeySize, greaterThanOrEqualTo(35));
      // и нигде не помещается меньше минимума с запасом: слова с крупным шрифтом
      final g = IntroGeometry.of(
        const Size(320, 568),
        textScale: 1.3,
        line2Lines: 2,
        safeBottom: 34,
      );
      expect(g.padKeysBottom, lessThanOrEqualTo(568 - 34 - 8 + 1e-6));
      expect(g.padKeySize, greaterThanOrEqualTo(40));
      final free = IntroGeometry.of(const Size(390, 844), safeBottom: 34);
      expect(free.padScale, free.scale);
      expect(free.padKeyGapY, closeTo(12, 1e-9));
    });

    test('нижняя безопасная зона учитывается всегда', () {
      for (final safe in [0.0, 20.0, 80.0]) {
        final g = IntroGeometry.of(const Size(320, 568), safeBottom: safe);
        expect(g.padKeysBottom, lessThanOrEqualTo(568 - safe - 8 + 1e-6));
      }
    });
  });

  group('появление', () {
    test('эмблема: прозрачность линейно, размытие 5 → 0, масштаб с 0,55 с перелётом', () {
      final start = emblemAt(Duration.zero);
      expect(start.alpha, 0);
      expect(start.scale, closeTo(0.55, 1e-9));
      expect(start.blur, 5);
      final mid = emblemAt(const Duration(milliseconds: 350));
      expect(mid.alpha, closeTo(0.5, 1e-9));
      expect(mid.blur, closeTo(2.5, 1e-9));
      final end = emblemAt(const Duration(milliseconds: 700));
      expect(end.alpha, 1);
      expect(end.blur, 0);
      expect(end.scale, closeTo(1, 1e-9));
      // лёгкий перелёт: где-то по пути масштаб больше 1
      var peak = 0.0;
      for (var ms = 0; ms <= 700; ms += 10) {
        final s = emblemAt(Duration(milliseconds: ms)).scale;
        if (s > peak) peak = s;
      }
      expect(peak, greaterThan(1.0));
      expect(peak, lessThan(1.1));
      expect(emblemAt(const Duration(seconds: 5)).alpha, 1);
    });

    test('буквы: старт строки и шаг; строка 1 с 350 мс, строка 2 с 550 мс', () {
      Duration ms(int v) => Duration(milliseconds: v);
      expect(greetingLetterAt(0, 0, ms(350)), 0);
      expect(greetingLetterAt(0, 0, ms(351)), greaterThan(0));
      expect(greetingLetterAt(0, 3, ms(350 + 3 * 34)), 0);
      expect(greetingLetterAt(0, 3, ms(350 + 3 * 34 + 1)), greaterThan(0));
      expect(greetingLetterAt(0, 0, ms(350 + 650)), 1);
      expect(greetingLetterAt(1, 0, ms(549)), 0);
      expect(greetingLetterAt(1, 0, ms(550)), 0);
      expect(greetingLetterAt(1, 2, ms(550 + 2 * 40 + 650)), 1);
      expect(greetingLetterAt(1, 2, ms(550 + 2 * 40 + 649)), lessThan(1));
      // ease-out cubic: на трети пути уже больше трети
      expect(greetingLetterAt(0, 0, ms(350 + 217)), greaterThan(0.6));
    });

    test('конец появления считается по последней букве', () {
      expect(greetingLineEnd(0, 12).inMilliseconds, 350 + 11 * 34 + 650);
      expect(greetingLineEnd(1, 7).inMilliseconds, 550 + 6 * 40 + 650);
      expect(greetingLettersEnd(12, 7).inMilliseconds, 550 + 6 * 40 + 650);
      expect(greetingLettersEnd(30, 1).inMilliseconds, 350 + 29 * 34 + 650);
      expect(greetingLettersEnd(3, 20).inMilliseconds, 550 + 19 * 40 + 650);
      expect(greetingLineEnd(0, 0).inMilliseconds, 350 + 650);
    });
  });

  group('имя длиннее строки', () {
    final style = TextStyle(
      fontFamily: 'Roboto',
      fontSize: 39,
      fontWeight: FontWeight.w600,
    );

    test('короткое имя остаётся как есть', () {
      final fit = fitName('Ибрагим', style, 328);
      expect(fit.fontSize, 39);
      expect(fit.lines, 1);
    });

    test('чуть длиннее строки сжимается, но не мельче 0,72 от размера', () {
      var name = 'Александр';
      var fit = fitName(name, style, 220);
      while (fit.fontSize == 39 && name.length < 40) {
        name += 'а';
        fit = fitName(name, style, 220);
      }
      expect(fit.lines, 1);
      expect(fit.fontSize, lessThan(39));
      expect(fit.fontSize, greaterThanOrEqualTo(39 * 0.72));
    });

    test('очень длинное имя переносится на две строки на сжатом размере', () {
      final fit = fitName('Константин-Александр Мустафаевич', style, 200);
      expect(fit.lines, 2);
      expect(fit.fontSize, closeTo(39 * 0.72, 1e-9));
    });

    test('после подгонки имя не шире строки, строк не больше двух (лишнее обрезается многоточием)', () {
      for (final name in [
        'Ибрагим',
        'Александрович',
        'Константин-Александр Мустафаевич',
        'Ааааааааааааааааааааааааааааааааааааааа',
      ]) {
        final fit = fitName(name, style, 250);
        final painter = TextPainter(
          text: TextSpan(
            text: name,
            style: style.copyWith(fontSize: fit.fontSize),
          ),
          textDirection: TextDirection.ltr,
          maxLines: fit.lines,
          ellipsis: fit.lines > 1 ? '…' : null,
        )..layout(maxWidth: 250);
        expect(painter.width, lessThanOrEqualTo(250.01), reason: name);
        expect(
          painter.computeLineMetrics().length,
          lessThanOrEqualTo(2),
          reason: name,
        );
      }
    });

    test('пустое имя и нулевая ширина не ломаются', () {
      expect(fitName('', style, 100).lines, 1);
      expect(fitName('Ибрагим', style, 0).lines, 1);
    });
  });

  group('композиция свечений', () {
    const card = Rect.fromLTWH(0, 0, 276, 156);
    const screen = Rect.fromLTWH(0, 0, 390, 844);

    GlowSpec spec(Color c) => glowComposition.firstWhere((s) => s.color == c);

    test('три круга, бирюзовое снизу, оранжевое сверху всех', () {
      expect(glowComposition.map((s) => s.color), [
        BrandColors.glowTeal,
        BrandColors.glowBlue,
        BrandColors.glowOrange,
      ]);
    });

    test(
      'центры долями поверхности: оранжевое вверху справа, синее внизу слева',
      () {
        for (final rect in [screen, card]) {
          final (orange, _) = glowGeometry(spec(BrandColors.glowOrange), rect);
          final (blue, _) = glowGeometry(spec(BrandColors.glowBlue), rect);
          final (teal, _) = glowGeometry(spec(BrandColors.glowTeal), rect);
          expect(orange.dx / rect.width, closeTo(0.88, 1e-9));
          expect(orange.dy / rect.height, closeTo(0.20, 1e-9));
          expect(blue.dx / rect.width, closeTo(0.10, 1e-9));
          expect(blue.dy / rect.height, closeTo(0.74, 1e-9));
          expect(teal.dx / rect.width, closeTo(0.60, 1e-9));
          expect(teal.dy / rect.height, closeTo(0.55, 1e-9));
        }
      },
    );

    test(
      'диаметр долей ширины: на карточке 276 × 156 оба цвета в видимой части',
      () {
        final (_, orangeR) = glowGeometry(spec(BrandColors.glowOrange), card);
        final (_, blueR) = glowGeometry(spec(BrandColors.glowBlue), card);
        expect(orangeR * 2, closeTo(0.95 * 276, 1e-9));
        expect(blueR * 2, closeTo(1.15 * 276, 1e-9));
        final (oc, _) = glowGeometry(spec(BrandColors.glowOrange), card);
        final (bc, _) = glowGeometry(spec(BrandColors.glowBlue), card);
        expect(card.contains(oc), isTrue);
        expect(card.contains(bc), isTrue);
      },
    );

    test('усиление: ×1,7 с потолком 1, спокойное значение при 1', () {
      final orange = spec(BrandColors.glowOrange);
      final blue = spec(BrandColors.glowBlue);
      final teal = spec(BrandColors.glowTeal);
      expect(glowAlphaOf(orange, 1), 0.55);
      expect(glowAlphaOf(orange, 1.7), closeTo(0.935, 1e-9));
      expect(
        glowAlphaOf(blue, 1.7),
        1,
        reason: '0,60 × 1,7 = 1,02 → потолок 1',
      );
      expect(glowAlphaOf(teal, 1.7), closeTo(0.34, 1e-9));
      expect(glowGainAt(0), 1);
      expect(glowGainAt(1), 1.7);
      expect(glowGainAt(0.5), closeTo(1.35, 1e-9));
      expect(glowGainAt(3), 1.7);
      expect(glowGainAt(-1), 1);
    });
  });
}
