import 'dart:math' as math;
import 'dart:ui';

import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/brand/collapse_timeline.dart';
import 'package:app/app/brand/hero_stage.dart';
import 'package:flutter/animation.dart' show Cubic;
import 'package:flutter_test/flutter_test.dart';

// Схлопывание, вариант A (пружина), как чистая функция времени: пружина, форма, радиус, свечение по краю, возврат усиления свечений
// фона, слова и эмблема, моменты. Время поддельное (числа), виджетов нет. Размеры экрана: 390 × 844, 402 × 874, 430 × 932.

const double _sh = 150; // SH: старт пружины от начала схлопывания

const _screens = [Size(390, 844), Size(402, 874), Size(430, 932)];

CollapseTimeline _timeline(Size size, [Rect? card]) => CollapseTimeline(
  screen: Offset.zero & size,
  card: card ?? Rect.fromLTWH(16, 140, size.width - 32, 190),
);

CollapseFrame _at(double ms, [Size size = const Size(390, 844), Rect? card]) {
  final f = CollapseFrame();
  _timeline(size, card).frameAt(ms, f);
  return f;
}

void main() {
  group('пружина', () {
    test(
      'p(0) = 0 и до SH, максимум не больше 1,1, после 1000 мс |1 − p| < 0,01',
      () {
        expect(springAt(0), 0);
        expect(springAt(-50), 0);
        var peak = 0.0;
        for (var ms = 0.0; ms <= 3000; ms += 1) {
          final p = springAt(ms);
          expect(p, greaterThanOrEqualTo(0));
          if (p > peak) peak = p;
        }
        expect(peak, lessThanOrEqualTo(1.1));
        expect(peak, greaterThan(1.02), reason: 'лёгкий отскок есть');
        expect(peak, closeTo(1.046, 0.005));
        for (var ms = 1000.0; ms <= 3000; ms += 25) {
          expect((1 - springAt(ms)).abs(), lessThan(0.01), reason: '$ms мс');
        }
      },
    );

    test('формула: ζ = 0,7, ω = 12 рад/с, ω_d = ω √(1 − ζ²)', () {
      expect(collapseSpringDamping, 0.7);
      expect(collapseSpringOmega, 12);
      const z = 0.7;
      const w = 12.0;
      final wd = w * math.sqrt(1 - z * z);
      for (final ms in <double>[50, 120, 250, 400, 800]) {
        final x = ms / 1000;
        final expected =
            1 -
            math.exp(-z * w * x) *
                (math.cos(wd * x) + z * w / wd * math.sin(wd * x));
        expect(springAt(ms), closeTo(expected, 1e-12), reason: '$ms мс');
      }
      // через 100 мс уже заметно сдвинулась, через 366 мс первый перелёт (π / ω_d)
      expect(springAt(100), greaterThan(0.2));
      expect(springAt(366), greaterThan(1.04));
    });

    test('старт пружины SH = 150 мс от начала схлопывания', () {
      expect(CollapseMoments.springStart, 150);
      expect(_at(149).p, 0);
      expect(_at(150).p, 0);
      expect(_at(151).p, greaterThan(0));
      expect(_at(149).blooming, isFalse);
      expect(_at(150).blooming, isTrue);
    });
  });

  group('форма: от всего экрана к карточке', () {
    for (final size in _screens) {
      test(
        '${size.width.toInt()} × ${size.height.toInt()}: прямоугольник по формуле на каждом кадре, без отрицательных размеров, внутри экрана ± отскок',
        () {
          final card = Rect.fromLTWH(16, 140, size.width - 32, 190);
          final t = _timeline(size, card);
          final f = CollapseFrame();
          t.frameAt(0, f);
          expect(
            f.background,
            Offset.zero & size,
            reason: 'до SH форма во весь экран',
          );
          for (var ms = 0.0; ms <= 3000; ms += 16) {
            t.frameAt(ms, f);
            final p = springAt(ms - _sh);
            final r = f.background;
            expect(r.left, closeTo(card.left * p, 1e-9), reason: 'x, $ms мс');
            expect(r.top, closeTo(card.top * p, 1e-9), reason: 'y, $ms мс');
            expect(
              r.width,
              closeTo(size.width + (card.width - size.width) * p, 1e-9),
            );
            expect(
              r.height,
              closeTo(size.height + (card.height - size.height) * p, 1e-9),
            );
            expect(r.width, greaterThanOrEqualTo(0));
            expect(r.height, greaterThanOrEqualTo(0));
            // внутри экрана, с запасом на отскок (±60 pt от потолка)
            expect(r.left, greaterThanOrEqualTo(-60));
            expect(r.top, greaterThanOrEqualTo(-60));
            expect(r.right, lessThanOrEqualTo(size.width + 60));
            expect(r.bottom, lessThanOrEqualTo(size.height + 60));
          }
          t.frameAt(3000, f);
          expect(f.background.left, closeTo(card.left, 0.1));
          expect(f.background.top, closeTo(card.top, 0.1));
          expect(f.background.width, closeTo(card.width, 0.1));
          expect(f.background.height, closeTo(card.height, 0.1));
        },
      );
    }

    test(
      'размеры карточки берутся из переданного прямоугольника, не хардкод',
      () {
        final a = _at(
          3000,
          const Size(390, 844),
          const Rect.fromLTWH(10, 100, 300, 120),
        );
        expect(a.background.width, closeTo(300, 0.1));
        expect(a.background.height, closeTo(120, 0.1));
        final b = _at(
          3000,
          const Size(390, 844),
          const Rect.fromLTWH(40, 60, 250, 200),
        );
        expect(b.background.left, closeTo(40, 0.1));
        expect(b.background.height, closeTo(200, 0.1));
      },
    );

    test('заливка формы непрозрачна на каждом кадре, с первого', () {
      for (var ms = 0.0; ms <= 3000; ms += 16) {
        expect(_at(ms).fillAlpha, 1, reason: '$ms мс');
      }
    });
  });

  group('радиус', () {
    for (final size in _screens) {
      test(
        '${size.width.toInt()} × ${size.height.toInt()}: ≤ min(w, h) / 2 на каждом кадре, шаг 16 мс, соседние кадры ≤ 6 pt',
        () {
          final t = _timeline(size);
          final f = CollapseFrame();
          t.frameAt(0, f);
          var previous = f.backgroundRadius;
          expect(previous, 44, reason: 'радиус экрана');
          for (var ms = 16.0; ms <= 3000; ms += 16) {
            t.frameAt(ms, f);
            expect(
              f.backgroundRadius,
              lessThanOrEqualTo(f.background.shortestSide / 2 + 1e-9),
              reason: '$ms мс',
            );
            expect(
              (f.backgroundRadius - previous).abs(),
              lessThanOrEqualTo(6),
              reason: '$ms мс: $previous → ${f.backgroundRadius}',
            );
            expect(f.backgroundRadius, greaterThanOrEqualTo(6));
            previous = f.backgroundRadius;
          }
          expect(previous, closeTo(22, 0.1), reason: 'у карточки 22');
        },
      );
    }

    test('формула: max(6, lerp(44 → 22, clamp(p, 0, 1)))', () {
      for (final ms in <double>[160, 200, 260, 400, 800]) {
        final p = springAt(ms - _sh);
        final expected = math.max(6, 44 + (22 - 44) * p.clamp(0.0, 1.0));
        expect(
          _at(ms).backgroundRadius,
          closeTo(expected, 1e-9),
          reason: '$ms мс',
        );
      }
    });

    test('на отскоке (p > 1) радиус не уходит ниже радиуса карточки: p зажат в 0…1', () {
      var checked = 0;
      for (var ms = 150.0; ms <= 1500; ms += 4) {
        final f = _at(ms);
        if (f.p > 1) {
          expect(
            f.backgroundRadius,
            closeTo(22, 1e-9),
            reason: '$ms мс, p = ${f.p}',
          );
          checked++;
        }
      }
      expect(checked, greaterThan(20));
    });

    test('потолок min(w, h) / 2 действует на малой форме', () {
      final t = CollapseTimeline(
        screen: const Rect.fromLTWH(0, 0, 40, 40),
        card: const Rect.fromLTWH(5, 5, 20, 12),
      );
      final f = CollapseFrame();
      for (var ms = 0.0; ms <= 1500; ms += 16) {
        t.frameAt(ms, f);
        expect(
          f.backgroundRadius,
          lessThanOrEqualTo(f.background.shortestSide / 2 + 1e-9),
          reason: '$ms мс',
        );
      }
    });
  });

  group('свечение по краю', () {
    for (final size in _screens) {
      test(
        '${size.width.toInt()} × ${size.height.toInt()}: ровно 0 до SH и после SH + 1200, внутри максимум > 0, огибающая 650 + 550',
        () {
          var max = 0.0;
          for (var ms = 0.0; ms < _sh; ms += 10) {
            expect(_at(ms, size).edge, 0, reason: 'до SH, $ms мс');
          }
          for (var ms = _sh; ms <= _sh + 1200; ms += 8) {
            final e = _at(ms, size).edge;
            if (e > max) max = e;
            expect(e, greaterThanOrEqualTo(0));
          }
          expect(max, greaterThan(0));
          expect(
            max,
            closeTo(1.8, 1e-9),
            reason: 'на старте пружины p = 0: 0,35 + 3,5 ≥ 1, сила 1,8',
          );
          for (var ms = _sh + 1200.0; ms <= _sh + 3000; ms += 50) {
            expect(_at(ms, size).edge, 0, reason: 'после SH + 1200, $ms мс');
          }
        },
      );
    }

    test('формула: env × clamp(0,35 + 3,5·|1 − p|, 0, 1) × 1,8', () {
      for (final t in <double>[0, 100, 300, 650, 800, 1000, 1199]) {
        final p = springAt(t);
        final env = (1 - (t - 650) / 550).clamp(0.0, 1.0);
        final expected =
            env * (0.35 + 3.5 * (1 - p).abs()).clamp(0.0, 1.0) * 1.8;
        expect(
          edgeIntensityAt(t, p),
          closeTo(expected, 1e-12),
          reason: 't = $t',
        );
        expect(_at(_sh + t).edge, closeTo(expected, 1e-9));
      }
      expect(edgeIntensityAt(-1, 0), 0);
      expect(edgeIntensityAt(1200, 1), 0);
      expect(edgeIntensityAt(5000, 0), 0);
    });

    test('огибающая держится 650 мс, потом линейно 550 мс к нулю; пульсирует, пока форма пружинит', () {
      // при p, близком к 1, интенсивность мала: пульсирует только пока форма движется
      expect(
        edgeIntensityAt(100, 0.25),
        greaterThan(edgeIntensityAt(100, 0.99)),
      );
      expect(edgeIntensityAt(600, 1.0), closeTo(0.35 * 1.8, 1e-9));
      expect(edgeIntensityAt(925, springAt(925)), lessThan(0.35 * 1.8 * 0.6));
    });

    test('ореол и кромка: формулы alpha, размытия, распространения', () {
      final h = haloAt(1.8);
      expect(h.alpha, closeTo(0.55, 1e-9), reason: '0,55 × min(1, 1,8)');
      expect(h.blur, closeTo(10 + 34 * 1.8, 1e-9));
      expect(h.spread, closeTo(2 + 10 * 1.8, 1e-9));
      final low = haloAt(0.4);
      expect(low.alpha, closeTo(0.55 * 0.4, 1e-9));
      expect(low.blur, closeTo(10 + 34 * 0.4, 1e-9));
      expect(low.spread, closeTo(2 + 10 * 0.4, 1e-9));
      expect(rimAlphaAt(1.8), closeTo(0.85, 1e-9));
      expect(rimAlphaAt(0.5), closeTo(0.425, 1e-9));
      expect(rimAlphaAt(0), 0);
      expect(collapseRimWidth, 3);
      expect(collapseEdgeStrength, 1.8);
    });

    test('свечение следует за формой: в кадре та же форма, что в прямоугольнике фона', () {
      // интенсивность и прямоугольник считаются из одного кадра: ореол и кромка рисуются по `background` и `backgroundRadius` кадра
      for (final ms in <double>[160, 220, 300, 500, 900]) {
        final f = _at(ms);
        expect(f.edge, greaterThan(0));
        expect(
          f.background.width,
          isNot(390),
          reason: 'форма уже движется на $ms мс',
        );
      }
    });
  });

  group('усиление свечений фона', () {
    test(
      'возврат 1,7 → 1 за 900 мс по кривой 1 − (1 − u)³, старт возврата = SH',
      () {
        expect(_at(0).glowDecay, 0);
        expect(_at(_sh).glowDecay, 0);
        expect(_at(_sh + 450).glowDecay, closeTo(1 - math.pow(0.5, 3), 1e-9));
        expect(_at(_sh + 900).glowDecay, 1);
        expect(_at(_sh + 2000).glowDecay, 1);
        // усиление кадра при стартовом 1,7
        for (final ms in <double>[
          0,
          100,
          _sh,
          _sh + 300,
          _sh + 900,
          _sh + 1500,
        ]) {
          final d = _at(ms).glowDecay;
          final gain = 1.7 + (1 - 1.7) * d;
          expect(gain, lessThanOrEqualTo(1.7 + 1e-9));
          expect(gain, greaterThanOrEqualTo(1 - 1e-9));
        }
        expect(1.7 + (1 - 1.7) * _at(_sh + 900).glowDecay, closeTo(1, 1e-9));
        expect(1.7 + (1 - 1.7) * _at(_sh).glowDecay, closeTo(1.7, 1e-9));
        var previous = 0.0;
        for (var ms = _sh; ms <= _sh + 900; ms += 16) {
          final d = _at(ms).glowDecay;
          expect(d, greaterThanOrEqualTo(previous));
          previous = d;
        }
      },
    );
  });

  group('слова и эмблема', () {
    test('слова вверх на 30 pt за 350 мс с затуханием, эмблема 1 → 0,9 и затухание за 250 мс', () {
      final f0 = _at(0);
      expect(f0.wordsRise, 0);
      expect(f0.wordsAlpha, 1);
      expect(f0.badgeScale, 1);
      expect(f0.badgeAlpha, 1);
      expect(_at(175).wordsRise, closeTo(15, 1e-9));
      expect(_at(175).wordsAlpha, closeTo(0.5, 1e-9));
      expect(_at(350).wordsRise, 30);
      expect(_at(350).wordsAlpha, 0);
      expect(_at(125).badgeAlpha, closeTo(0.5, 1e-9));
      expect(_at(125).badgeScale, closeTo(0.95, 1e-9));
      expect(_at(250).badgeAlpha, 0);
      expect(_at(250).badgeScale, closeTo(0.9, 1e-9));
      expect(collapseWordsRise, 30);
    });
  });

  group('каскад «Обзора» от SH', () {
    test('заголовок с SH + 300 мс, блоки под карточкой с SH + 150 + 80 k, каждый за 400 мс', () {
      double start(int i) => i == 0 ? 0.3 : 0.15 + 0.08 * (i - 1);
      for (var i = 0; i < 5; i++) {
        expect(
          CascadeItem.progress(i, start(i) - 0.001),
          0,
          reason: 'элемент $i до старта',
        );
        expect(
          CascadeItem.progress(i, start(i) + 0.2),
          closeTo(0.5, 1e-9),
          reason: 'элемент $i на полпути',
        );
        expect(CascadeItem.progress(i, start(i) + 0.4), closeTo(1, 1e-9));
      }
      expect(CascadeItem.progress(0, 0.2), 0, reason: 'заголовок позже блоков');
      expect(CascadeItem.progress(1, 0.2), greaterThan(0));
    });
  });

  group('моменты и времена «Обзора»', () {
    test('открытие от SH: секунды, плашка над «ı» с SH + 800, конец всего', () {
      expect(_at(100).openSeconds, closeTo(-0.05, 1e-9));
      expect(_at(150).openSeconds, 0);
      expect(_at(1150).openSeconds, closeTo(1, 1e-9));
      expect(_at(900).barSeconds, -1);
      expect(_at(950).barSeconds, closeTo(0, 1e-9));
      expect(_at(1350).barSeconds, closeTo(0.4, 1e-9));
      // плитки с SH + 450 + 90 i, цифры 1000 мс: последняя кончает на SH + 450 + 270 + 1000
      expect(CollapseMoments.edgeEnd, 1350);
      expect(CollapseMoments.end, 150 + 450 + 270 + 1000);
      expect(_at(1869).isDone, isFalse);
      expect(_at(1870).isDone, isTrue);
    });

    test('константы «Обзора»: заголовок 300, блоки 150 + 80 k по 400 мс, название 350 на 300, плитки 450 + 90 i, буквы 350 шаг 60 по 500', () {
      expect(cascadeTitleStart.inMilliseconds, 300);
      expect(cascadeStart.inMilliseconds, 150);
      expect(cascadeStep.inMilliseconds, 80);
      expect(cascadeItemDuration.inMilliseconds, 400);
      expect(contentStart.inMilliseconds, 350);
      expect(contentTitleReveal.inMilliseconds, 300);
      expect((contentStart + contentTileDelay).inMilliseconds, 450);
      expect(contentTileStep.inMilliseconds, 90);
      expect(contentTileDuration.inMilliseconds, 400);
      expect(contentTileRise, 12);
      expect(contentCountUp.inMilliseconds, 1000);
      expect(contentLogoLetterStep.inMilliseconds, 60);
      expect(contentLogoLetterDuration.inMilliseconds, 500);
      expect(contentLogoRise, 10);
      expect(contentBarStart.inMilliseconds, 800);
      expect(contentBarDuration.inMilliseconds, 400);
      expect(contentBarCurve, const Cubic(0.34, 1.56, 0.64, 1));
      expect(collapseGlowReturn.inMilliseconds, 900);
      expect(collapseSpringStart.inMilliseconds, 150);
    });
  });

  group('кадр (8К)', () {
    List<Object?> fields(CollapseFrame f) => [
      f.background,
      f.backgroundRadius,
      f.p,
      f.blooming,
      f.fillAlpha,
      f.edge,
      f.glowDecay,
      f.wordsRise,
      f.wordsAlpha,
      f.badgeScale,
      f.badgeAlpha,
      f.openSeconds,
      f.barSeconds,
      f.ms,
    ];

    test('frameAt перезаписывает каждое поле: грязный кадр равен свежему (поэтому сброс перед первым кадром защитный)', () {
      final timeline = CollapseTimeline(
        screen: const Rect.fromLTWH(0, 0, 390, 844),
        card: const Rect.fromLTWH(16, 90, 358, 300),
      );
      for (final ms in <double>[0, 100, 150, 400, 900, 1300, 2500]) {
        final dirty = CollapseFrame()
          ..background = const Rect.fromLTWH(1, 2, 3, 4)
          ..backgroundRadius = 99
          ..p = 7
          ..blooming = ms < 150
          ..fillAlpha = 0.1
          ..edge = 5
          ..glowDecay = 0.7
          ..wordsRise = 55
          ..wordsAlpha = 0.3
          ..badgeScale = 3
          ..badgeAlpha = 0.2
          ..openSeconds = 42
          ..barSeconds = 42
          ..ms = 9999;
        final fresh = CollapseFrame();
        timeline.frameAt(ms, dirty);
        timeline.frameAt(ms, fresh);
        expect(fields(dirty), fields(fresh), reason: '$ms мс');
      }
    });

    test('reset возвращает начальный кадр', () {
      final f = CollapseFrame()
        ..background = const Rect.fromLTWH(1, 2, 3, 4)
        ..p = 1
        ..blooming = true
        ..edge = 2
        ..ms = 500
        ..openSeconds = 3;
      f.reset();
      expect(fields(f), fields(CollapseFrame()));
      expect(f.background, Rect.zero);
      expect(f.openSeconds, -1);
    });
  });
}
