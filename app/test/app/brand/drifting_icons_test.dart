import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app/app/brand/brand_glyphs.dart';
import 'package:app/app/brand/brand_gradient.dart';
import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/brand/drifting_icons_background.dart';
import 'package:app/app/brand/drifting_icons_layout.dart';
import 'package:app/app/money_loader.dart';
import 'package:app/app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

// Фон из знаков: раскладка (чистая функция размера и времени), прозрачность у краёв, контуры знаков, движение и «Уменьшить
// движение». Проверки считаются от констант `brand_motion.dart`, а не от их значений: подкрутка скорости или угла тесты не ломает,
// пока раскладка остаётся допустимой.

const _phones = [Size(390, 844), Size(320, 568), Size(430, 932)];

/// Включает анимацию на время одного теста и возвращает прежнее значение (охрана `money_loader_guard_test.dart`).
void enableAnimations() {
  final before = moneyLoaderAnimationsEnabled;
  moneyLoaderAnimationsEnabled = true;
  addTearDown(() => moneyLoaderAnimationsEnabled = before);
}

RibbonViewport _vp(Size s) => RibbonViewport(s.width, s.height);

/// Точные границы контура по выборке точек вдоль него (`Path.getBounds` у дуг считает по контрольным точкам и даёт запас).
Rect _tight(Path p) {
  var l = double.infinity, t = double.infinity;
  var r = -double.infinity, b = -double.infinity;
  for (final m in p.computeMetrics()) {
    for (var i = 0; i <= 400; i++) {
      final o = m.getTangentForOffset(m.length * i / 400)!.position;
      l = math.min(l, o.dx);
      t = math.min(t, o.dy);
      r = math.max(r, o.dx);
      b = math.max(b, o.dy);
    }
  }
  return Rect.fromLTRB(l, t, r, b);
}

/// Знаки раскладки в каноническом порядке: по номеру в плитке, затем сверху вниз.
List<PlacedIcon> _sorted(List<PlacedIcon> l) => [...l]
  ..sort((a, b) {
    final c = a.slot.compareTo(b.slot);
    return c != 0 ? c : a.y.compareTo(b.y);
  });

void _expectSameLayout(List<PlacedIcon> a, List<PlacedIcon> b) {
  final x = _sorted(a), y = _sorted(b);
  expect(y.length, x.length);
  for (var i = 0; i < x.length; i++) {
    expect(y[i].slot, x[i].slot);
    expect(y[i].x, closeTo(x[i].x, 1e-6), reason: 'slot ${x[i].slot} x');
    expect(y[i].y, closeTo(x[i].y, 1e-6), reason: 'slot ${x[i].slot} y');
    expect(y[i].opacity, closeTo(x[i].opacity, 1e-9));
  }
}

void main() {
  group('раскладка: чистая функция размера и времени', () {
    test('в момент 0 и через период раскладка совпадает (цикл без шва)', () {
      for (final s in [
        ..._phones,
        const Size(200, 300),
        const Size(1200, 2400),
      ]) {
        final period = ribbonPeriodSeconds(_vp(s));
        for (final t in [0.0, 3.7, period / 3, period - 0.01]) {
          _expectSameLayout(
            ribbonLayoutAt(_vp(s), t),
            ribbonLayoutAt(_vp(s), t + period),
          );
        }
        _expectSameLayout(
          ribbonLayoutAt(_vp(s), 0),
          ribbonLayoutAt(_vp(s), period),
        );
        _expectSameLayout(
          ribbonLayoutAt(_vp(s), 0),
          ribbonLayoutAt(_vp(s), 5 * period),
        );
      }
    });

    test('период равен длине плитки, делённой на скорость', () {
      for (final s in _phones) {
        expect(
          ribbonPeriodSeconds(_vp(s)),
          closeTo(ribbonTileLength(_vp(s)) / ribbonSpeedPtPerSec, 1e-9),
        );
        expect(
          ribbonTileLength(_vp(s)),
          inInclusiveRange(ribbonMinTileLength, ribbonMaxTileLength),
        );
      }
    });

    test('движение: вниз и вправо под заданным углом со скоростью ribbonSpeedPtPerSec', () {
      for (final s in _phones) {
        final a = ribbonLayoutAt(_vp(s), 10);
        final b = ribbonLayoutAt(_vp(s), 11);
        // тот же знак (номер в плитке и копия): ближайшая к смещению точка, без перескока через плитку
        final tile = ribbonTileLength(_vp(s));
        var checked = 0;
        for (final p in a) {
          for (final q in b) {
            if (q.slot != p.slot) continue;
            final dx = q.x - p.x, dy = q.y - p.y;
            final dist = math.sqrt(dx * dx + dy * dy);
            // другая копия (на плитку дальше) — не тот же знак
            if ((dist - ribbonSpeedPtPerSec).abs() > 1e-6) continue;
            expect(dy, greaterThan(0));
            expect(dx, greaterThan(0));
            expect(
              math.atan2(dx, dy) * 180 / math.pi,
              closeTo(ribbonAngleDeg, 1e-6),
            );
            checked++;
          }
        }
        expect(checked, greaterThan(10), reason: '$s, плитка $tile');
      }
    });

    test('порядок видов фиксирован и совпадает с номерами в плитке', () {
      expect(RibbonKind.values.map((k) => k.name).toList(), [
        'rouble',
        'chart',
        'ai',
        'calendar',
        'shield',
        'coins',
        'wallet',
        'truck',
        'receipt',
        'percent',
        'pie',
        'box',
        'growth',
        'bag',
        'calculator',
        'card',
        'store',
      ]);
      expect(ribbonTileCount, 17);
      for (final s in _phones) {
        for (final t in [0.0, 12.0]) {
          for (final i in ribbonLayoutAt(_vp(s), t)) {
            expect(i.kind, RibbonKind.values[i.slot]);
          }
        }
      }
      // вдоль движения знаки одной плитки идут в этом порядке
      final l = ribbonLayoutAt(_vp(_phones[0]), 0);
      final u = <int, double>{};
      final theta = ribbonAngleDeg * math.pi / 180;
      for (final i in l) {
        final along = i.x * math.sin(theta) + i.y * math.cos(theta);
        u[i.slot] = math.min(u[i.slot] ?? double.infinity, along);
      }
      final tile = ribbonTileLength(_vp(_phones[0]));
      final order = u.keys.toList()
        ..sort((a, b) => (u[a]! % tile).compareTo(u[b]! % tile));
      // порядок по положению внутри плитки — по номерам, начиная с какого-то (цикл)
      final start = order.indexOf(0);
      expect([
        for (var i = 0; i < 17; i++) order[(start + i) % 17],
      ], List.generate(17, (i) => i));
    });

    test('размер и поворот каждого знака в допустимых пределах', () {
      for (var slot = 0; slot < ribbonTileCount; slot++) {
        expect(
          ribbonSizeOf(slot),
          inInclusiveRange(ribbonIconMinSize, ribbonIconMaxSize),
        );
        expect(
          ribbonRotationOf(slot) * 180 / math.pi,
          inInclusiveRange(-14, 14),
        );
      }
      expect(ribbonTileCount, 17);
    });

    test('рассыпаны без колонок: поперечные положения попарно различаются не меньше чем на 0,04 ширины полосы', () {
      for (final s in [
        ..._phones,
        const Size(200, 300),
        const Size(1200, 2400),
      ]) {
        final v = _vp(s);
        final band = ribbonBand(v);
        final cross = [
          for (var i = 0; i < ribbonTileCount; i++)
            (ribbonCrossOf(v, i) - band.start) / band.extent,
        ];
        for (var i = 0; i < cross.length; i++) {
          for (var j = i + 1; j < cross.length; j++) {
            expect(
              (cross[i] - cross[j]).abs(),
              greaterThanOrEqualTo(0.04),
              reason: '$s: знаки $i и $j в одной колонке',
            );
          }
        }
      }
    });

    test('полоса по поперечной оси на 6 равных частей: в каждой есть знак и ни в одной не больше 5', () {
      final v = _vp(_phones[0]);
      final band = ribbonBand(v);
      final parts = List<int>.filled(6, 0);
      for (var i = 0; i < ribbonTileCount; i++) {
        final f = (ribbonCrossOf(v, i) - band.start) / band.extent;
        expect(f, inInclusiveRange(0, 1));
        parts[math.min(5, (f * 6).floor())]++;
      }
      for (var k = 0; k < 6; k++) {
        expect(parts[k], inInclusiveRange(1, 5), reason: 'часть $k: $parts');
      }
    });

    test('поперечные доли не зависят от размера экрана (одна раскладка в долях полосы)', () {
      for (var i = 0; i < ribbonTileCount; i++) {
        final f = ribbonCrossFractionOf(i);
        for (final s in _phones) {
          final band = ribbonBand(_vp(s));
          expect(
            (ribbonCrossOf(_vp(s), i) - band.start) / band.extent,
            closeTo(f, 1e-12),
          );
        }
      }
    });

    test('равномерный темп по ленте: шаг между соседними по порядку знаками от 0,5 до 1,8 среднего, с учётом стыка плиток', () {
      for (final s in _phones) {
        final tile = ribbonTileLength(_vp(s));
        final u = [
          for (var i = 0; i < ribbonTileCount; i++) ribbonAlongOf(i, tile),
        ];
        for (final x in u) {
          expect(x, inExclusiveRange(0, tile));
        }
        final mean = tile / ribbonTileCount;
        for (var i = 0; i < u.length; i++) {
          final next = i == u.length - 1 ? u[0] + tile : u[i + 1];
          final step = next - u[i];
          expect(step, greaterThanOrEqualTo(0.5 * mean), reason: '$s шаг $i');
          expect(step, lessThanOrEqualTo(1.8 * mean), reason: '$s шаг $i');
        }
      }
    });

    test('никакие три видимых знака не лежат почти на одной прямой (в том числе вдоль осей экрана)', () {
      // Площадь треугольника из трёх центров видимых знаков не меньше порога на 720 фазах цикла на трёх размерах экрана. Порог
      // подобран по результату: у закреплённой раскладки (17 знаков) минимум около 424 pt², взято 300 (заметно меньше: три знака на расстоянии
      // 100 pt друг от друга с отклонением от прямой меньше 5° дают площадь около 435, около 2° около 175). Расстояния между
      // знаками порядка 100 pt, так что площадь меньше порога означает почти прямую.
      const threshold = 300.0;
      for (final s in _phones) {
        final v = _vp(s);
        final period = ribbonPeriodSeconds(v);
        var minArea = double.infinity;
        for (var k = 0; k < 720; k++) {
          final vis = ribbonLayoutAt(
            v,
            period * k / 720,
          ).where((i) => i.isVisibleOn(v)).toList();
          for (var a = 0; a < vis.length; a++) {
            for (var b = a + 1; b < vis.length; b++) {
              for (var c = b + 1; c < vis.length; c++) {
                final area =
                    ((vis[b].x - vis[a].x) * (vis[c].y - vis[a].y) -
                            (vis[c].x - vis[a].x) * (vis[b].y - vis[a].y))
                        .abs() /
                    2;
                minArea = math.min(minArea, area);
              }
            }
          }
        }
        expect(
          minArea,
          greaterThanOrEqualTo(threshold),
          reason: '$s: минимум $minArea pt²',
        );
      }
    });

    test('порог площади ловит почти прямую: положительный контроль', () {
      // три знака на одной прямой дают площадь 0, на «почти прямой» меньше порога
      double area(Offset a, Offset b, Offset c) =>
          ((b.dx - a.dx) * (c.dy - a.dy) - (c.dx - a.dx) * (b.dy - a.dy))
              .abs() /
          2;
      expect(
        area(const Offset(0, 0), const Offset(100, 0), const Offset(200, 0)),
        0,
      );
      expect(
        area(const Offset(0, 0), const Offset(100, 2), const Offset(200, 0)),
        lessThan(250),
      );
      expect(
        area(const Offset(0, 0), const Offset(100, 60), const Offset(200, 0)),
        greaterThan(250),
      );
    });

    test('все знаки внутри допустимой зоны с учётом размера', () {
      final theta = ribbonAngleDeg * math.pi / 180;
      // на узком экране 200 pt дорожка в 12% ширины полосы ближе к краю, чем радиус крупного знака: там проверяется только отрисовка
      for (final s in [..._phones, const Size(1200, 2400)]) {
        final v = _vp(s);
        final band = ribbonBand(v);
        final tile = ribbonTileLength(v);
        final coverage = s.width * math.sin(theta) + s.height * math.cos(theta);
        for (final t in [0.0, 9.0, 20.0, 33.3]) {
          for (final i in ribbonLayoutAt(v, t)) {
            // поперёк: знак целиком в полосе, которую занимает экран
            final w = i.x * math.cos(theta) - i.y * math.sin(theta);
            final ink = ribbonInkRadiusFactor * i.size;
            expect(
              w - ink,
              greaterThanOrEqualTo(band.start - 1e-6),
              reason: '$s slot ${i.slot}',
            );
            expect(
              w + ink,
              lessThanOrEqualTo(band.start + band.extent + 1e-6),
              reason: '$s slot ${i.slot}',
            );
            // вдоль: в пределах экрана и запаса
            final u = i.x * math.sin(theta) + i.y * math.cos(theta);
            expect(u, greaterThanOrEqualTo(-ribbonIconMaxSize - tile));
            expect(u, lessThanOrEqualTo(coverage + ribbonIconMaxSize));
          }
        }
      }
    });

    test('расстояние между краями любых двух знаков не меньше зазора', () {
      for (final s in _phones) {
        final v = _vp(s);
        final period = ribbonPeriodSeconds(v);
        var minGap = double.infinity;
        for (var k = 0; k < 720; k++) {
          final l = ribbonLayoutAt(v, period * k / 720);
          for (var a = 0; a < l.length; a++) {
            for (var b = a + 1; b < l.length; b++) {
              final dx = l[a].x - l[b].x, dy = l[a].y - l[b].y;
              final gap =
                  math.sqrt(dx * dx + dy * dy) - (l[a].size + l[b].size) / 2;
              minGap = math.min(minGap, gap);
            }
          }
        }
        expect(
          minGap,
          greaterThanOrEqualTo(ribbonMinGapPt),
          reason: '$s: зазор $minGap',
        );
      }
    });

    test('на экране видно от 8 до 12 знаков на трёх размерах телефона', () {
      for (final s in _phones) {
        final v = _vp(s);
        final period = ribbonPeriodSeconds(v);
        var lo = 99, hi = 0, sum = 0;
        const n = 720;
        for (var k = 0; k < n; k++) {
          final c = ribbonLayoutAt(
            v,
            period * k / n,
          ).where((i) => i.isVisibleOn(v)).length;
          lo = math.min(lo, c);
          hi = math.max(hi, c);
          sum += c;
        }
        expect(lo, greaterThanOrEqualTo(8), reason: '$s: минимум $lo');
        expect(hi, lessThanOrEqualTo(12), reason: '$s: максимум $hi');
        // и в среднем «редко»: заметно меньше предела
        expect(sum / n, lessThan(11), reason: '$s');
      }
    });
  });

  group('прозрачность на краях', () {
    test('у верхней и нижней границы 0, посередине ribbonIconOpacity', () {
      for (final h in [568.0, 844.0, 932.0]) {
        expect(ribbonOpacityAt(0, h), 0);
        expect(ribbonOpacityAt(h, h), 0);
        expect(ribbonOpacityAt(-20, h), 0);
        expect(ribbonOpacityAt(h + 20, h), 0);
        expect(ribbonOpacityAt(h / 2, h), ribbonIconOpacity);
        expect(
          ribbonOpacityAt(ribbonEdgeFade * h, h),
          closeTo(ribbonIconOpacity, 1e-12),
        );
        expect(
          ribbonOpacityAt(h - ribbonEdgeFade * h, h),
          closeTo(ribbonIconOpacity, 1e-12),
        );
      }
    });

    test('плавно растёт от края внутрь и симметрична сверху и снизу', () {
      const h = 844.0;
      var prev = 0.0;
      for (var y = 0.0; y <= ribbonEdgeFade * h; y += 2) {
        final o = ribbonOpacityAt(y, h);
        expect(o, greaterThanOrEqualTo(prev - 1e-12));
        expect(o, closeTo(ribbonOpacityAt(h - y, h), 1e-12));
        expect(o, lessThanOrEqualTo(ribbonIconOpacity + 1e-12));
        prev = o;
      }
      // на половине ступени ровно половина (плавная ступень симметрична)
      expect(
        ribbonOpacityAt(ribbonEdgeFade * h / 2, h),
        closeTo(ribbonIconOpacity / 2, 1e-12),
      );
    });

    test('ступень плавная (сглаженная), а не линейная: на четверти ширины ступени 15,625% полной', () {
      const h = 844.0;
      expect(
        ribbonOpacityAt(ribbonEdgeFade * h / 4, h),
        closeTo(ribbonIconOpacity * 0.15625, 1e-12),
      );
      expect(
        ribbonOpacityAt(ribbonEdgeFade * h * 3 / 4, h),
        closeTo(ribbonIconOpacity * 0.84375, 1e-12),
      );
    });

    test('прозрачность знаков раскладки берётся по высоте центра', () {
      for (final i in ribbonLayoutAt(_vp(_phones[0]), 7)) {
        expect(
          i.opacity,
          closeTo(ribbonOpacityAt(i.y, _phones[0].height), 1e-12),
        );
      }
    });
  });

  group('контуры знаков', () {
    test('все 17 видов нарисованы, непустые и в сетке 24 × 24 с запасом 0,5 (со штрихом 1,6)', () {
      expect(ribbonGlyphPaths(), hasLength(17));
      for (final k in RibbonKind.values) {
        final b = _tight(ribbonGlyphPath(k));
        expect(b.isEmpty, isFalse, reason: k.name);
        // со штрихом знак не ближе 0,5 к краю сетки
        final inked = b.inflate(ribbonStrokeUnits / 2);
        expect(inked.left, greaterThanOrEqualTo(0.5), reason: k.name);
        expect(inked.top, greaterThanOrEqualTo(0.5), reason: k.name);
        expect(inked.right, lessThanOrEqualTo(23.5), reason: k.name);
        expect(inked.bottom, lessThanOrEqualTo(23.5), reason: k.name);
      }
    });

    test('все 17 видов встречаются в плитке ровно по разу, новые знаки не стоят рядом друг с другом и с коробкой', () {
      final v = _vp(_phones[0]);
      final inTile = ribbonSlots(v).map((s) => s.kind).toList();
      expect(inTile.toSet(), RibbonKind.values.toSet());
      expect(inTile, hasLength(17));
      for (final k in RibbonKind.values) {
        expect(inTile.where((x) => x == k), hasLength(1), reason: k.name);
      }
      int at(RibbonKind k) => RibbonKind.values.indexOf(k);
      int dist(RibbonKind a, RibbonKind b) {
        final d = (at(a) - at(b)).abs();
        return math.min(d, RibbonKind.values.length - d);
      }

      for (final (a, b) in [
        (RibbonKind.truck, RibbonKind.bag),
        (RibbonKind.truck, RibbonKind.box),
        (RibbonKind.bag, RibbonKind.box),
      ]) {
        expect(
          dist(a, b),
          greaterThanOrEqualTo(2),
          reason: '${a.name} и ${b.name} рядом',
        );
      }
    });

    test('машина и пакет разбираются и лежат в сетке', () {
      for (final k in [RibbonKind.truck, RibbonKind.bag]) {
        final b = _tight(ribbonGlyphPath(k));
        expect(b.isEmpty, isFalse);
        expect(b.left, greaterThanOrEqualTo(1.5), reason: k.name);
        expect(b.right, lessThanOrEqualTo(22.5), reason: k.name);
        expect(b.top, greaterThanOrEqualTo(1.5), reason: k.name);
        expect(b.bottom, lessThanOrEqualTo(22.5), reason: k.name);
      }
      expect(
        () => parseSvgPath(ribbonGlyphSvg[RibbonKind.bag]!),
        returnsNormally,
      );
      expect(
        () => parseSvgPath(ribbonGlyphSvg[RibbonKind.truck]!),
        returnsNormally,
      );
      // машина: кузов, кабина и два колеса — четыре контура; пакет: корпус и ручка — два
      expect(ribbonGlyphPath(RibbonKind.truck).computeMetrics().length, 4);
      expect(ribbonGlyphPath(RibbonKind.bag).computeMetrics().length, 2);
      final truck = _tight(ribbonGlyphPath(RibbonKind.truck));
      expect(
        truck.width,
        closeTo(19, 0.1),
        reason: 'машина шире остальных (около 19 единиц)',
      );
    });

    test('контур строится один раз: повторный вызов отдаёт тот же объект', () {
      for (final k in RibbonKind.values) {
        expect(
          identical(ribbonGlyphPath(k), ribbonGlyphPath(k)),
          isTrue,
          reason: k.name,
        );
      }
    });

    test('первые пять знаков берутся у индикатора MoneyLoader', () {
      for (var g = 0; g < moneyLoaderGlyphCount; g++) {
        final expected = Path();
        for (final p in moneyLoaderGlyphPaths(g)) {
          expected.addPath(p, Offset.zero);
        }
        expect(
          ribbonGlyphPath(RibbonKind.values[g]).getBounds(),
          expected.getBounds(),
          reason: 'знак $g',
        );
      }
      expect(
        moneyLoaderGlyphPaths(2),
        hasLength(2),
        reason: '«AI»: квадрат и буквы в одной толщине',
      );
    });

    test('границы десяти знаков по заданным путям', () {
      Rect b(RibbonKind k) => _tight(ribbonGlyphPath(k));
      void near(Rect r, double l, double t, double rr, double bb, String n) {
        expect(r.left, closeTo(l, 0.1), reason: '$n left');
        expect(r.top, closeTo(t, 0.1), reason: '$n top');
        expect(r.right, closeTo(rr, 0.1), reason: '$n right');
        expect(r.bottom, closeTo(bb, 0.1), reason: '$n bottom');
      }

      near(b(RibbonKind.coins), 5, 3.5, 19, 19.5, 'монеты');
      near(b(RibbonKind.wallet), 3, 3.5, 21, 19, 'кошелёк');
      near(b(RibbonKind.receipt), 6, 3, 18, 21, 'чек');
      near(b(RibbonKind.percent), 5, 5, 19, 19, 'процент');
      near(b(RibbonKind.growth), 3, 7, 21, 17, 'рост');
      near(b(RibbonKind.card), 3, 5, 21, 19, 'карта');
      near(b(RibbonKind.calculator), 5, 3, 19, 21, 'калькулятор');
      near(b(RibbonKind.store), 4, 4, 20, 20, 'магазин');
      near(b(RibbonKind.box), 3.5, 2.5, 20.5, 21.5, 'коробка');
      near(b(RibbonKind.truck), 2, 6, 21, 19.5, 'машина');
      // круговая: дуга радиуса 9 вокруг (12, 12) и линии к центру
      final pie = b(RibbonKind.pie);
      near(pie, 3.6, 3, 21, 20.5, 'круговая');
    });
  });

  group('коробка со скотчем', () {
    // Контуры по порядку: 0 — корпус (грани), 1 — ребро между крышкой и боковинами, 2 — вертикальное ребро, 3 и 4 — линии ленты,
    // 5 — закрывающая черта нижнего края ленты.
    List<ui.PathMetric> contours() =>
        ribbonGlyphPath(RibbonKind.box).computeMetrics().toList();

    // Ребра коробки (сетка 24 × 24): левое верхнее ребро крышки, ребро между крышкой и правой гранью, высота правой боковины.
    const lidLeftEdge = (Offset(3.5, 7), Offset(12, 2.5));
    const lidRightEdge = (Offset(12, 11.5), Offset(20.5, 7));
    const sideHeight = 17.0 - 7.0;

    double distToSegment(Offset p, (Offset, Offset) e) {
      final ab = e.$2 - e.$1;
      final t =
          (((p - e.$1).dx * ab.dx + (p - e.$1).dy * ab.dy) /
                  (ab.dx * ab.dx + ab.dy * ab.dy))
              .clamp(0.0, 1.0);
      return (p - (e.$1 + ab * t)).distance;
    }

    test('шесть контуров: корпус, рёбра, две линии ленты и закрывающая черта; контуры разбираются', () {
      expect(
        ribbonGlyphSvg[RibbonKind.box],
        'M12 2.5l8.5 4.5v10L12 21.5 3.5 17V7zM3.5 7L12 11.5 20.5 7M12 11.5v10M6.6 5.35l8.5 4.5v3M8.9 4.15l8.5 4.5v3M15.1 12.85l2.3-1.2',
      );
      final c = contours();
      expect(c, hasLength(6));
      expect(c[0].isClosed, isTrue);
      for (var i = 1; i < 6; i++) {
        expect(c[i].isClosed, isFalse, reason: 'контур $i');
      }
      expect(
        () => parseSvgPath(ribbonGlyphSvg[RibbonKind.box]!),
        returnsNormally,
      );
    });

    test('верхние концы ленты на левом верхнем ребре крышки, места перехода на правую грань на ребре между крышкой и правой гранью (допуск 0,1)', () {
      final c = contours();
      final diagonal = (const Offset(8.5, 4.5)).distance;
      for (final i in [3, 4]) {
        final m = c[i];
        final start = m.getTangentForOffset(0)!.position;
        final bend = m.getTangentForOffset(diagonal)!.position;
        expect(
          distToSegment(start, lidLeftEdge),
          lessThan(0.1),
          reason: 'верхний конец $i: $start',
        );
        expect(
          distToSegment(bend, lidRightEdge),
          lessThan(0.1),
          reason: 'переход на правую грань $i: $bend',
        );
        // по крышке линия параллельна ребру (8,5 × 4,5), по боковине вертикальна
        final end = m.getTangentForOffset(m.length)!.position;
        expect(end.dx, closeTo(bend.dx, 1e-5));
        expect(end.dy, greaterThan(bend.dy));
      }
    });

    test('вертикальные участки ленты 3 единицы, то есть 30% высоты боковины (допуск 0,05)', () {
      final c = contours();
      final diagonal = (const Offset(8.5, 4.5)).distance;
      for (final i in [3, 4]) {
        final vertical = c[i].length - diagonal;
        expect(vertical, closeTo(3, 1e-4), reason: 'контур $i');
        expect(vertical / sideHeight, closeTo(0.3, 0.05), reason: 'контур $i');
      }
    });

    test('закрывающая черта начинается и кончается в нижних концах вертикалей и параллельна ребру между крышкой и правой гранью (допуск 2°)', () {
      final c = contours();
      final bottomA = c[3].getTangentForOffset(c[3].length)!.position;
      final bottomB = c[4].getTangentForOffset(c[4].length)!.position;
      final close = c[5];
      final start = close.getTangentForOffset(0)!.position;
      final end = close.getTangentForOffset(close.length)!.position;
      expect((start - bottomA).distance, lessThan(1e-4));
      expect((end - bottomB).distance, lessThan(1e-4));
      double angle(Offset v) => math.atan2(v.dy, v.dx) * 180 / math.pi;
      final edge = angle(lidRightEdge.$2 - lidRightEdge.$1);
      final stroke = angle(end - start);
      expect(
        (stroke - edge).abs(),
        lessThan(2),
        reason: 'черта $stroke°, ребро $edge°',
      );
    });

    test('знак целиком в сетке с запасом 0,5 (со штрихом)', () {
      final b = _tight(ribbonGlyphPath(RibbonKind.box))
          .inflate(ribbonStrokeUnits / 2);
      expect(b.left, greaterThanOrEqualTo(0.5));
      expect(b.top, greaterThanOrEqualTo(0.5));
      expect(b.right, lessThanOrEqualTo(23.5));
      expect(b.bottom, lessThanOrEqualTo(23.5));
    });

    test(
      'остальные знаки не менялись: пути прежние, всего двенадцать SVG-путей',
      () {
        expect(ribbonGlyphSvg.length, 12);
        expect(
          ribbonGlyphSvg[RibbonKind.store],
          'M4 9l1.5-5h13L20 9M4 9a2.7 2.7 0 0 0 5.3 0 2.7 2.7 0 0 0 5.4 0A2.7 2.7 0 0 0 20 9M5 12v8h14v-8M10 20v-4h4v4',
        );
        expect(ribbonGlyphSvg[RibbonKind.growth], 'M3 17l6-6 4 4 8-8M15 7h6v6');
      },
    );
  });

  group('разбор SVG-пути', () {
    test('относительные и абсолютные команды, неявное повторение', () {
      final p = parseSvgPath('M3 17l6-6 4 4 8-8');
      final m = p.computeMetrics().toList();
      expect(m, hasLength(1));
      expect(
        m.single.length,
        closeTo(math.sqrt(72) + math.sqrt(32) + math.sqrt(128), 1e-3),
      );
      expect(_tight(p), const Rect.fromLTRB(3, 7, 21, 17));
    });

    test('числа слитно через минус и точку, нулевые отрезки точек', () {
      final p = parseSvgPath('M9 12h.01M12 12h.01');
      expect(p.computeMetrics().length, 2);
      expect(p.getBounds().left, 9);
      expect(p.getBounds().right, closeTo(12.01, 1e-5));
      final q = parseSvgPath('M5 6.5v5c0 1.7 3.1 3 7 3s7-1.3 7-3v-5');
      expect(q.getBounds().left, 5);
      expect(q.getBounds().right, 19);
    });

    test('дуга приходит в заданную точку', () {
      final p = parseSvgPath('M20.6 15.5A9 9 0 1 1 8.5 3.4');
      final m = p.computeMetrics().single;
      final end = m.getTangentForOffset(m.length)!.position;
      expect(end.dx, closeTo(8.5, 1e-3));
      expect(end.dy, closeTo(3.4, 1e-3));
    });

    test('Z замыкает подконтур, S отражает контрольную точку', () {
      final z = parseSvgPath('M6 3h12v18l-3-2-3 2-3-2-3 2z');
      expect(z.computeMetrics().single.isClosed, isTrue);
      final s = parseSvgPath('M0 0c0 1 1 2 2 2s2 1 2 -2');
      expect(s.getBounds().right, closeTo(4, 1e-5));
    });

    test('неподдерживаемая команда и путь не с команды отвергаются', () {
      expect(() => parseSvgPath('M0 0Q1 1 2 2'), throwsFormatException);
      expect(() => parseSvgPath('5 5'), throwsFormatException);
      expect(() => parseSvgPath('M0'), throwsFormatException);
    });
  });

  group('виджет: движение и «Уменьшить движение»', () {
    Widget host(Size size, {bool reduceMotion = false, double textScale = 1}) =>
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              disableAnimations: reduceMotion,
              textScaler: TextScaler.linear(textScale),
            ),
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: const DriftingIconsBackground(),
            ),
          ),
        );

    /// Окно теста нужного размера (иначе виджет упирается в 800 × 600) и сам виджет.
    Future<void> show(
      WidgetTester tester,
      Size size, {
      bool reduceMotion = false,
      double textScale = 1,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        host(size, reduceMotion: reduceMotion, textScale: textScale),
      );
    }

    DriftingIconsPainter painter(WidgetTester tester) {
      final paints = tester.widgetList<CustomPaint>(
        find.descendant(
          of: find.byType(DriftingIconsBackground),
          matching: find.byType(CustomPaint),
        ),
      );
      return paints
          .map((p) => p.painter)
          .whereType<DriftingIconsPainter>()
          .single;
    }

    AnimationController controller(WidgetTester tester) =>
        painter(tester).progress as AnimationController;

    testWidgets(
      'флаг тестов выключает анимацию: ни одного тикера, pumpAndSettle не висит',
      (tester) async {
        expect(
          moneyLoaderAnimationsEnabled,
          isFalse,
          reason: 'flutter_test_config',
        );
        await show(tester, _phones[0]);
        expect(tester.hasRunningAnimations, isFalse);
        await tester.pumpAndSettle();
        expect(controller(tester).value, 0);
      },
    );

    testWidgets(
      '«Уменьшить движение»: лента стоит, контроллер не запускается',
      (tester) async {
        enableAnimations();
        await show(tester, _phones[0], reduceMotion: true);
        expect(tester.hasRunningAnimations, isFalse);
        expect(controller(tester).isAnimating, isFalse);
        await tester.pump(const Duration(seconds: 7));
        expect(controller(tester).value, 0);
        await tester.pumpAndSettle();
      },
    );

    testWidgets('без флага и без «Уменьшить движение» лента движется', (
      tester,
    ) async {
      enableAnimations();
      await show(tester, _phones[0]);
      await tester.pump();
      expect(tester.hasRunningAnimations, isTrue);
      final c = controller(tester);
      expect(c.duration, driftingIconsPeriod(_phones[0]));
      final v0 = c.value;
      final before = ribbonLayoutAt(
        _vp(_phones[0]),
        v0 * ribbonPeriodSeconds(_vp(_phones[0])),
      );
      await tester.pump(const Duration(seconds: 5));
      expect(c.value, isNot(v0));
      expect(
        c.value,
        closeTo(v0 + 5 / ribbonPeriodSeconds(_vp(_phones[0])), 0.01),
      );
      final after = ribbonLayoutAt(
        _vp(_phones[0]),
        c.value * ribbonPeriodSeconds(_vp(_phones[0])),
      );
      // позиции сдвинулись на speed · 5 с вдоль движения
      expect(
        after.first.x == before.first.x && after.first.y == before.first.y,
        isFalse,
      );
      // повтор: через период значение возвращается к началу, не останавливается
      await tester.pump(
        Duration(seconds: ribbonPeriodSeconds(_vp(_phones[0])).ceil()),
      );
      expect(c.isAnimating, isTrue);
    });

    testWidgets('включение «Уменьшить движение» на ходу останавливает ленту', (
      tester,
    ) async {
      enableAnimations();
      await show(tester, _phones[0]);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.hasRunningAnimations, isTrue);
      await show(tester, _phones[0], reduceMotion: true);
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('контроллер снимается вместе с виджетом', (tester) async {
      enableAnimations();
      await show(tester, _phones[0]);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.hasRunningAnimations, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'другой размер (поворот экрана) меняет период и не ломает ленту',
      (tester) async {
        enableAnimations();
        await show(tester, _phones[0]);
        await tester.pump(const Duration(seconds: 2));
        await show(tester, const Size(844, 390));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          controller(tester).duration,
          driftingIconsPeriod(const Size(844, 390)),
        );
        expect(controller(tester).isAnimating, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('вне семантики, не ловит нажатия', (tester) async {
      final handle = tester.ensureSemantics();
      await show(tester, _phones[0]);
      expect(
        find.descendant(
          of: find.byType(DriftingIconsBackground),
          matching: find.byType(ExcludeSemantics),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(DriftingIconsBackground),
          matching: find.byType(IgnorePointer),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: find.byType(DriftingIconsBackground),
          matching: find.byType(RepaintBoundary),
        ),
        findsWidgets,
      );
      handle.dispose();
    });

    for (final s in [
      const Size(200, 300),
      const Size(320, 568),
      const Size(390, 844),
      const Size(1200, 2400),
    ]) {
      for (final scale in [1.0, 3.0]) {
        testWidgets(
          'рисуется без ошибок: ${s.width.toInt()}x${s.height.toInt()}, textScale $scale',
          (tester) async {
            tester.view.physicalSize = s;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            await show(tester, s, textScale: scale);
            expect(tester.takeException(), isNull);
            expect(tester.getSize(find.byType(DriftingIconsBackground)), s);
          },
        );
      }
    }
  });

  group('кисть: на кадр только готовая плитка', () {
    test('2–4 копии плитки встык одним поворотом, без контуров и слоёв', () {
      final c = AnimationController(
        vsync: const TestVSync(),
        duration: const Duration(seconds: 10),
      );
      addTearDown(c.dispose);
      c.value = 0.3;
      const size = Size(390, 844);
      final v = _vp(size);
      final tile = renderRibbonTile(v, 1, BrandColors.white);
      addTearDown(tile.dispose);
      final painter = DriftingIconsPainter(
        tile: tile,
        viewport: v,
        progress: c,
      );
      final canvas = _RecordingCanvas();
      painter.paint(canvas, size);

      final images = canvas.args('drawImageRect');
      expect(images.length, inInclusiveRange(2, 4));
      // ни контуров, ни слоёв, ни картинок целиком, ни разбора контуров
      for (final banned in [
        'drawPath',
        'saveLayer',
        'drawPicture',
        'drawShadow',
        'drawVertices',
      ]) {
        expect(canvas.count(banned), 0, reason: banned);
      }
      // один поворот на −θ и один сдвиг начала полосы
      final theta = ribbonAngleDeg * math.pi / 180;
      expect(canvas.args('rotate').map((a) => a.single).toList(), [-theta]);
      final band = ribbonBand(v);
      expect(canvas.args('translate').single, [
        band.start * math.cos(theta),
        -band.start * math.sin(theta),
      ]);
      // копии лежат встык: шаг между верхами равен длине плитки, первая начинается раньше экрана, последняя заходит за него
      final tileLength = ribbonTileLength(v);
      final tops = [for (final a in images) (a[2] as Rect).top];
      for (var i = 1; i < tops.length; i++) {
        expect(tops[i] - tops[i - 1], closeTo(tileLength, 1e-6));
      }
      final shift = c.value * tileLength;
      expect(
        (tops.first - shift) % tileLength,
        closeTo(0, 1e-6),
        reason: 'сдвиг по модулю длины плитки',
      );
      expect(tops.first, lessThanOrEqualTo(0));
      final coverage =
          size.width * math.sin(theta) + size.height * math.cos(theta);
      expect(tops.last + tileLength, greaterThanOrEqualTo(coverage));
      // каждая копия — вся плитка шириной с полосу, без сглаживания краёв (иначе между копиями шов)
      for (final a in images) {
        final dst = a[2] as Rect;
        expect(dst.width, closeTo(band.extent, 1e-9));
        expect(dst.height, closeTo(tileLength, 1e-9));
        expect((a[3] as Paint).isAntiAlias, isFalse);
      }
    });

    test('сдвиг по модулю: на фазе 0 и на фазе 1 (конец периода) кадр один и тот же', () {
      final c = AnimationController(
        vsync: const TestVSync(),
        duration: const Duration(seconds: 10),
      );
      addTearDown(c.dispose);
      const size = Size(390, 844);
      final v = _vp(size);
      final tile = renderRibbonTile(v, 1, BrandColors.white);
      addTearDown(tile.dispose);
      final painter = DriftingIconsPainter(
        tile: tile,
        viewport: v,
        progress: c,
      );
      List<double> tops(double value) {
        c.value = value;
        final canvas = _RecordingCanvas();
        painter.paint(canvas, size);
        return [
          for (final a in canvas.args('drawImageRect')) (a[2] as Rect).top,
        ];
      }

      final a = tops(0), b = tops(1);
      final tile0 = ribbonTileLength(v);
      // на конце периода сдвиг ровно на плитку: те же копии, возможно на одну больше или меньше с краю
      expect(
        {for (final t in a) (t % tile0).toStringAsFixed(6)},
        {for (final t in b) (t % tile0).toStringAsFixed(6)},
      );
    });

    test('в painter нет контуров, слоёв, прозрачности и теней (проверка по исходнику)', () {
      final source = File('lib/app/brand/drifting_icons_background.dart')
          .readAsStringSync();
      final start = source.indexOf('class DriftingIconsPainter');
      final painter = source.substring(
        start,
        source.indexOf('/// Период ленты на экране'),
      );
      for (final banned in [
        'drawPath',
        'Path(',
        'saveLayer',
        'ShaderMask',
        'Opacity',
        'BackdropFilter',
        'ImageFilter',
        'MaskFilter',
      ]) {
        expect(painter, isNot(contains(banned)), reason: banned);
      }
      // и во всём файле нет слоёв и прозрачности виджетами
      for (final banned in [
        'saveLayer',
        'ShaderMask',
        'Opacity(',
        'FadeTransition',
        'BackdropFilter',
      ]) {
        expect(
          source.replaceAll(RegExp(r'//.*'), ''),
          isNot(contains(banned)),
          reason: banned,
        );
      }
    });
  });

  group('растр плитки', () {
    Widget app(
      Size size, {
      double dpr = 1,
      EdgeInsets insets = EdgeInsets.zero,
      Widget? child,
    }) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          devicePixelRatio: dpr,
          viewInsets: insets,
        ),
        child: child ?? const DriftingIconsBackground(),
      ),
    );

    testWidgets(
      'строится один раз, а не на кадр: при движении ленты число построений не растёт',
      (tester) async {
        enableAnimations();
        final before = DriftingIconsBackground.debugRasterCount;
        await tester.pumpWidget(app(_phones[0]));
        expect(DriftingIconsBackground.debugRasterCount, before + 1);
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(
          DriftingIconsBackground.debugRasterCount,
          before + 1,
          reason: 'за 60 кадров растр не пересоздавался',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'не пересоздаётся при смене viewInsets (клавиатура), пересоздаётся при смене размера экрана',
      (tester) async {
        await tester.pumpWidget(app(_phones[0]));
        final first = DriftingIconsBackground.debugRasterCount;
        for (final bottom in [50.0, 150.0, 300.0, 0.0]) {
          await tester.pumpWidget(
            app(_phones[0], insets: EdgeInsets.only(bottom: bottom)),
          );
        }
        expect(
          DriftingIconsBackground.debugRasterCount,
          first,
          reason: 'клавиатура растр не трогает',
        );
        await tester.pumpWidget(app(_phones[1]));
        expect(
          DriftingIconsBackground.debugRasterCount,
          first + 1,
          reason: 'другой размер экрана',
        );
        await tester.pumpWidget(app(_phones[1]));
        expect(
          DriftingIconsBackground.debugRasterCount,
          first + 1,
          reason: 'тот же размер: без пересоздания',
        );
      },
    );

    testWidgets(
      'пересоздаётся при смене devicePixelRatio, но не выше масштаба 2',
      (tester) async {
        await tester.pumpWidget(app(_phones[0], dpr: 1));
        final first = DriftingIconsBackground.debugRasterCount;
        await tester.pumpWidget(app(_phones[0], dpr: 2));
        expect(DriftingIconsBackground.debugRasterCount, first + 1);
        await tester.pumpWidget(app(_phones[0], dpr: 3));
        expect(
          DriftingIconsBackground.debugRasterCount,
          first + 1,
          reason: 'выше 2 растр не растёт (память)',
        );
      },
    );

    test(
      'размер растра: полоса экрана на длину плитки в пикселях масштаба',
      () {
        final v = _vp(_phones[0]);
        final band = ribbonBand(v);
        for (final scale in [1.0, 2.0]) {
          final image = renderRibbonTile(v, scale, BrandColors.white);
          addTearDown(image.dispose);
          expect(image.width, (band.extent * scale).ceil());
          expect(image.height, (ribbonTileLength(v) * scale).ceil());
        }
      },
    );

    testWidgets(
      'растр плитки содержит знаки белым с ribbonIconOpacity и пустые промежутки',
      (tester) async {
        late ByteData data;
        late int width, height;
        await tester.runAsync(() async {
          final image = renderRibbonTile(_vp(_phones[0]), 1, BrandColors.white);
          width = image.width;
          height = image.height;
          data = (await image.toByteData())!;
          image.dispose();
        });
        var painted = 0, maxAlpha = 0;
        for (var i = 0; i < width * height; i++) {
          final a = data.getUint8(i * 4 + 3);
          if (a > 0) painted++;
          maxAlpha = math.max(maxAlpha, a);
        }
        expect(painted, greaterThan(2000));
        expect(painted, lessThan(width * height ~/ 4), reason: 'знаки редкие');
        expect(
          maxAlpha,
          lessThanOrEqualTo((ribbonIconOpacity * 255).round() + 1),
        );
        expect(maxAlpha, greaterThan(10));
      },
    );

    testWidgets(
      'шов плиток: знак, торчащий за нижний край, дорисован и сверху (верх и низ растра не пустые там, где знаки пересекают край)',
      (tester) async {
        final v = _vp(_phones[0]);
        final tile = ribbonTileLength(v);
        // найти знак, пересекающий нижний край плитки или верхний; тогда в растре у края есть краска
        final crossing = [
          for (final s in ribbonSlots(v))
            if (s.u + s.size / 2 > tile || s.u - s.size / 2 < 0) s,
        ];
        // раскладка закреплена: если пересекающих нет, проверка шва ничего не проверяла бы
        expect(
          crossing,
          isNotEmpty,
          reason: 'на закреплённой раскладке есть знаки на стыке плиток',
        );
        late ByteData data;
        late int width, height;
        await tester.runAsync(() async {
          final image = renderRibbonTile(v, 1, BrandColors.white);
          width = image.width;
          height = image.height;
          data = (await image.toByteData())!;
          image.dispose();
        });
        bool rowHasInk(int y) {
          for (var x = 0; x < width; x++) {
            if (data.getUint8((y * width + x) * 4 + 3) > 0) return true;
          }
          return false;
        }

        // у стыка (первые и последние 8 строк) есть краска хотя бы с одной стороны
        final top = [for (var y = 0; y < 8; y++) rowHasInk(y)].contains(true);
        final bottom = [for (var y = height - 8; y < height; y++) rowHasInk(y)]
            .contains(true);
        expect(top || bottom, isTrue);
      },
    );
  });

  group('клавиатура: лента не перестраивается и не останавливается', () {
    Widget app(Size size, EdgeInsets insets) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size, viewInsets: insets),
        child: const DriftingIconsBackground(),
      ),
    );

    AnimationController controllerOf(WidgetTester tester) =>
        tester
                .widgetList<CustomPaint>(
                  find.descendant(
                    of: find.byType(DriftingIconsBackground),
                    matching: find.byType(CustomPaint),
                  ),
                )
                .map((p) => p.painter)
                .whereType<DriftingIconsPainter>()
                .single
                .progress
            as AnimationController;

    testWidgets(
      'при показе клавиатуры контроллер не останавливается, фаза идёт дальше, период и раскладка те же',
      (tester) async {
        enableAnimations();
        await tester.pumpWidget(app(_phones[0], EdgeInsets.zero));
        await tester.pump(const Duration(seconds: 1));
        final c = controllerOf(tester);
        final duration = c.duration;
        final painter = tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((p) => p.painter)
            .whereType<DriftingIconsPainter>()
            .single;
        var last = c.value;
        for (final bottom in [40.0, 120.0, 220.0, 300.0]) {
          await tester.pumpWidget(
            app(_phones[0], EdgeInsets.only(bottom: bottom)),
          );
          await tester.pump(const Duration(milliseconds: 250));
          expect(controllerOf(tester), same(c), reason: 'тот же контроллер');
          expect(
            c.isAnimating,
            isTrue,
            reason: 'лента идёт при клавиатуре $bottom',
          );
          expect(c.value, isNot(last), reason: 'фаза движется');
          last = c.value;
        }
        expect(
          c.duration,
          duration,
          reason: 'период не менялся: раскладка от клавиатуры не зависит',
        );
        final after = tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((p) => p.painter)
            .whereType<DriftingIconsPainter>()
            .single;
        expect(after.viewport, painter.viewport);
        expect(
          identical(after.tile, painter.tile),
          isTrue,
          reason: 'тот же растр',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    test(
      'раскладка ленты — функция размера и времени: клавиатуры в ней нет',
      () {
        // без комментариев: в них клавиатура упоминается
        String code(String path) =>
            File(path)
                .readAsStringSync()
                .split('\n')
                .map((l) => l.replaceFirst(RegExp(r'//.*$'), ''))
                .join('\n');
        final layout = code('lib/app/brand/drifting_icons_layout.dart');
        expect(layout, isNot(contains('viewInsets')));
        expect(layout, isNot(contains('MediaQuery')));
        final widget = code('lib/app/brand/drifting_icons_background.dart');
        expect(widget, isNot(contains('viewInsets')));
        expect(
          widget,
          isNot(contains('MediaQuery.of(')),
          reason: 'только sizeOf, devicePixelRatioOf, disableAnimationsOf',
        );
        expect(widget, isNot(contains('LayoutBuilder')));
        expect(widget, contains('MediaQuery.sizeOf(context)'));
      },
    );
  });

  group('полосы затухания у краёв', () {
    testWidgets(
      'цвет полос берётся из градиента фона, у края непрозрачные, к середине прозрачные, форма плавная',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(size: Size(390, 844)),
              child: const DriftingIconsBackground(),
            ),
          ),
        );
        final strips = tester
            .widgetList<DecoratedBox>(
              find.descendant(
                of: find.byType(DriftingIconsBackground),
                matching: find.byType(DecoratedBox),
              ),
            )
            .map((d) => d.decoration)
            .whereType<BoxDecoration>()
            .map((d) => d.gradient)
            .whereType<LinearGradient>()
            .toList();
        expect(strips, hasLength(2));
        final top = strips[0], bottom = strips[1];
        // верхняя: у края (начало) непрозрачная цвета верха градиента, к концу прозрачная цвета фона на доле ribbonEdgeFade
        expect(top.colors.first.a, 1);
        expect(top.colors.last.a, 0);
        expect(
          top.colors.first.toARGB32() & 0xFFFFFF,
          brandGradient.colors.first.toARGB32() & 0xFFFFFF,
        );
        final wantEnd = brandGradientColorAt(brandGradient, ribbonEdgeFade);
        expect(
          top.colors.last.toARGB32() & 0xFFFFFF,
          wantEnd.toARGB32() & 0xFFFFFF,
        );
        // нижняя: наоборот, непрозрачная у конца, цвет низа градиента
        expect(bottom.colors.first.a, 0);
        expect(bottom.colors.last.a, 1);
        expect(
          bottom.colors.last.toARGB32() & 0xFFFFFF,
          brandGradient.colors.last.toARGB32() & 0xFFFFFF,
        );
        expect(
          bottom.colors.first.toARGB32() & 0xFFFFFF,
          brandGradientColorAt(brandGradient, 1 - ribbonEdgeFade).toARGB32() &
              0xFFFFFF,
        );
        // форма плавной ступени: на середине полосы прозрачность знаков вдвое меньше, то есть непрозрачность полосы 0,5
        expect(top.colors[top.colors.length ~/ 2].a, closeTo(0.5, 0.01));
        // убывает монотонно от края внутрь
        for (var i = 1; i < top.colors.length; i++) {
          expect(
            top.colors[i].a,
            lessThanOrEqualTo(top.colors[i - 1].a + 1e-9),
          );
        }
        // высота полос — доля экрана
        final heights = tester
            .widgetList<Positioned>(
              find.descendant(
                of: find.byType(DriftingIconsBackground),
                matching: find.byType(Positioned),
              ),
            )
            .map((p) => p.height)
            .toList();
        expect(heights, [ribbonEdgeFade * 844, ribbonEdgeFade * 844]);
      },
    );

    test('brandGradientColorAt: цвета на остановках и середина участка', () {
      expect(brandGradientColorAt(brandGradient, 0), BrandColors.gradientTop);
      expect(
        brandGradientColorAt(brandGradient, 0.42),
        BrandColors.gradientMid,
      );
      expect(
        brandGradientColorAt(brandGradient, 1),
        BrandColors.gradientBottom,
      );
      expect(
        brandGradientColorAt(brandGradient, 0.21),
        Color.lerp(BrandColors.gradientTop, BrandColors.gradientMid, 0.5),
      );
      expect(brandGradientColorAt(brandGradient, -1), BrandColors.gradientTop);
      expect(
        brandGradientColorAt(brandGradient, 2),
        BrandColors.gradientBottom,
      );
    });
  });

  group('отрисовка в картинку', () {
    Future<({ByteData data, int width, int height})> render(
      WidgetTester tester,
      Size size,
    ) async {
      const key = Key('ribbon-shot');
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: MediaQueryData(size: size),
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: size.width,
                height: size.height,
                // тот же градиент, на котором лежит лента на экране входа
                child: const Stack(
                  fit: StackFit.expand,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(gradient: brandGradient),
                    ),
                    DriftingIconsBackground(),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      late ui.Image image;
      late ByteData data;
      await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(key),
        );
        image = await boundary.toImage();
        data = (await image.toByteData())!;
      });
      return (data: data, width: image.width, height: image.height);
    }

    Color px(({ByteData data, int width, int height}) s, int x, int y) {
      final o = (y * s.width + x) * 4;
      return Color.fromARGB(
        255,
        s.data.getUint8(o),
        s.data.getUint8(o + 1),
        s.data.getUint8(o + 2),
      );
    }

    testWidgets(
      'у верхнего и нижнего края картинка равна градиенту (знаки скрыты полосами), посередине есть знаки светлее фона',
      (tester) async {
        final shot = await render(tester, _phones[0]);
        // верхняя и нижняя строки: ровно цвет градиента (знаков нет)
        for (final x in [10, 100, 200, 380]) {
          final top = px(shot, x, 0),
              want = brandGradientColorAt(brandGradient, 0.5 / shot.height);
          expect(
            (top.r - want.r).abs() * 255,
            lessThanOrEqualTo(2),
            reason: 'верх x=$x',
          );
          final bottom = px(shot, x, shot.height - 1),
              wantB = brandGradientColorAt(
                brandGradient,
                (shot.height - 0.5) / shot.height,
              );
          expect(
            (bottom.b - wantB.b).abs() * 255,
            lessThanOrEqualTo(2),
            reason: 'низ x=$x',
          );
        }
        // в середине высоты: есть пиксели светлее фона (знаки), но не светлее фона больше чем на ribbonIconOpacity
        var brighter = 0;
        var maxLift = 0.0;
        for (var y = shot.height ~/ 3; y < 2 * shot.height ~/ 3; y++) {
          final bg = brandGradientColorAt(
            brandGradient,
            (y + 0.5) / shot.height,
          );
          for (var x = 0; x < shot.width; x++) {
            final c = px(shot, x, y);
            final lift = ((c.r - bg.r) + (c.g - bg.g) + (c.b - bg.b)) / 3;
            if (lift > 0.01) brighter++;
            maxLift = math.max(maxLift, lift);
          }
        }
        expect(brighter, greaterThan(500), reason: 'знаки нарисованы');
        expect(
          maxLift,
          lessThanOrEqualTo(ribbonIconOpacity + 0.02),
          reason: 'не ярче ribbonIconOpacity',
        );
        expect(maxLift, greaterThan(0.03));
      },
    );
  });
}

/// Canvas, который только записывает вызовы (имя и позиционные аргументы).
class _RecordingCanvas implements Canvas {
  final List<Invocation> calls = [];

  int count(String name) => calls.where((i) => _name(i) == name).length;

  List<List<Object?>> args(String name) => [
    for (final i in calls)
      if (_name(i) == name) i.positionalArguments,
  ];

  static String _name(Invocation i) =>
      i.memberName.toString().replaceAll(RegExp(r'Symbol\("|"\)'), '');

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add(invocation);
    return null;
  }
}
