import 'dart:io';
import 'dart:ui' as ui;

import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/brand/collapse_timeline.dart';
import 'package:app/app/brand/glow_backdrop.dart';
import 'package:app/app/brand/hero_stage.dart';
import 'package:app/core/state/section.dart';
import 'package:app/features/auth/ui/intro/intro_painter.dart';
import 'package:app/features/overview/data/highlights_models.dart';
import 'package:app/features/overview/ui/hero_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

// Что рисуют форма схлопывания и свечение по краю (вариант A): до SH слой приветствия рисует экран со свечениями, с SH форму рисует
// карточка «Обзора» (ореол под формой, форма, кромка поверх). Проверка по пикселям на трёх размерах экрана; охрана по исходникам:
// капсулы, капли, вспышки и смешивания янтарного с бирюзовым в коде фигуры нет.

const _sizes = [Size(390, 844), Size(402, 874), Size(430, 932)];

Rect _cardFor(Size s) => Rect.fromLTWH(16, 140, s.width - 32, 190);

CollapseFrame _frame(Size s, double ms) {
  final f = CollapseFrame();
  CollapseTimeline(screen: Offset.zero & s, card: _cardFor(s)).frameAt(ms, f);
  return f;
}

Future<RenderObject> _pumpPainter(
  WidgetTester tester,
  Size size,
  double ms, {
  bool cardOwns = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final s = IntroPaintState()
    ..screen = Offset.zero & size
    ..collapsing = true
    ..glowGain = glowSuccessGain
    ..cardOwnsForm = (() => cardOwns);
  CollapseTimeline(
    screen: Offset.zero & size,
    card: _cardFor(size),
  ).frameAt(ms, s.frame);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: CustomPaint(
        painter: IntroPainter(s, repaint: ValueNotifier<int>(0)),
        size: Size.infinite,
      ),
    ),
  );
  return tester.renderObject(find.byType(CustomPaint).last);
}

Future<ui.Image> _renderCard(
  WidgetTester tester,
  Size size,
  double ms, {
  double? edgeOverride,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final frame = _frame(size, ms);
  final stage = HeroStage()
    ..reveal.value = frame.openSeconds
    ..bloom.value = BloomPaint(
      rect: frame.background,
      radius: frame.backgroundRadius,
      glowGain: 1.7,
      edge: edgeOverride ?? frame.edge,
    );
  final key = GlobalKey();
  final card = _cardFor(size);
  await tester.pumpWidget(
    MaterialApp(
      home: RepaintBoundary(
        key: key,
        child: ColoredBox(
          color: const Color(0xFFF6F5F0),
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: EdgeInsets.fromLTRB(card.left, card.top, 0, 0),
              child: SizedBox(
                width: card.width,
                child: OverviewHeroCard(
                  section: const Section<Highlights>(data: Highlights.none),
                  companyName: 'Тест',
                  stage: stage,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  return (await tester.runAsync(() => boundary.toImage()))!;
}

Future<Color> _pixel(WidgetTester tester, ui.Image image, Offset at) async {
  final data = (await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
  ))!;
  final i = (at.dy.round() * image.width + at.dx.round()) * 4;
  final b = data.buffer.asUint8List();
  return Color.fromARGB(b[i + 3], b[i], b[i + 1], b[i + 2]);
}

const _light = Color(0xFFF6F5F0);
bool _isLight(Color c) =>
    (c.r - _light.r).abs() + (c.g - _light.g).abs() + (c.b - _light.b).abs() <
    0.03;
bool _olive(Color c) => c.r > c.b && c.g > c.b;

void main() {
  group('экран до SH (слой приветствия)', () {
    for (final size in _sizes) {
      testWidgets(
        '${size.width.toInt()} × ${size.height.toInt()}: форма во весь экран с радиусом 44, свечения тремя кругами в долях экрана',
        (tester) async {
          final render = await _pumpPainter(tester, size, 100);
          var matcher = paints
            ..clipRRect(
              rrect: RRect.fromRectAndRadius(
                Offset.zero & size,
                const Radius.circular(44),
              ),
            );
          for (final spec in glowComposition) {
            final (center, radius) = glowGeometry(spec, Offset.zero & size);
            matcher = matcher
              ..circle(x: center.dx, y: center.dy, radius: radius);
          }
          expect(render, matcher);
        },
      );

      testWidgets(
        '${size.width.toInt()} × ${size.height.toInt()}: с SH слой форму больше не рисует (её рисует карточка)',
        (tester) async {
          final render = await _pumpPainter(tester, size, 160, cardOwns: true);
          expect(render, isNot(paints..clipRRect()));
          expect(render, isNot(paints..circle()));
        },
      );

      testWidgets(
        '${size.width.toInt()} × ${size.height.toInt()}: пока карточка форму не приняла (нет её виджета или формы), слой продолжает её рисовать по таймлайну',
        (tester) async {
          for (final ms in <double>[160, 300, 700]) {
            final render = await _pumpPainter(tester, size, ms);
            final frame = _frame(size, ms);
            expect(
              render,
              paints..clipRRect(
                rrect: RRect.fromRectAndRadius(
                  frame.background,
                  Radius.circular(frame.backgroundRadius),
                ),
              ),
              reason: '$ms мс',
            );
          }
        },
      );
    }
  });

  group('форма и свечение по краю на карточке (пиксели)', () {
    for (final size in _sizes) {
      final name = '${size.width.toInt()} × ${size.height.toInt()}';

      testWidgets(
        '$name: внутри формы на каждом кадре пружины непрозрачный бирюзовый, не оливковый, не светлый фон; снаружи светлый фон',
        (tester) async {
          for (final ms in <double>[150, 170, 220, 300, 400, 600, 900]) {
            final frame = _frame(size, ms);
            final image = await _renderCard(tester, size, ms, edgeOverride: 0);
            final r = frame.background;
            final inside = await _pixel(
              tester,
              image,
              Offset(r.left + 20, r.center.dy),
            );
            expect(inside.a, 1, reason: '$ms мс');
            expect(
              _olive(inside),
              isFalse,
              reason: 'не жёлтый/оливковый на $ms мс: $inside',
            );
            expect(
              _isLight(inside),
              isFalse,
              reason: 'светлый фон не просвечивает на $ms мс',
            );
            expect(
              inside.b,
              greaterThan(inside.r),
              reason: 'бирюзовый на $ms мс: $inside',
            );
          }
          final frame = _frame(size, 600);
          final image = await _renderCard(tester, size, 600, edgeOverride: 0);
          final outside = await _pixel(
            tester,
            image,
            Offset(2, size.height - 20),
          );
          expect(
            _isLight(outside),
            isTrue,
            reason: 'за границей формы светлый фон «Обзора»',
          );
          expect(frame.background.height, lessThan(size.height));
        },
      );

      testWidgets(
        '$name: без свечения (edge = 0) край формы чистый: вне формы светлый фон, у кромки бирюзовый',
        (tester) async {
          final frame = _frame(size, 900);
          final image = await _renderCard(tester, size, 900, edgeOverride: 0);
          final r = frame.background;
          final out = await _pixel(
            tester,
            image,
            Offset(r.left - 6, r.center.dy),
          );
          final rim = await _pixel(
            tester,
            image,
            Offset(r.left + 1.5, r.center.dy),
          );
          expect(_isLight(out), isTrue);
          expect(_olive(rim), isFalse);
        },
      );

      testWidgets(
        '$name: свечение по краю рисуется: вне формы оранжевый ореол, у кромки оранжевая обводка; следует за формой кадр за кадром',
        (tester) async {
          double? lastLeft;
          for (final ms in <double>[160, 200, 300, 500]) {
            final frame = _frame(size, ms);
            expect(frame.edge, greaterThan(0.4), reason: '$ms мс');
            final image = await _renderCard(tester, size, ms);
            final r = frame.background;
            // у правого края (где экран и форма ещё не совпадают с границей окна)
            final y = r.center.dy;
            final halo = await _pixel(tester, image, Offset(r.left - 4, y));
            final rim = await _pixel(tester, image, Offset(r.left + 1.5, y));
            if (r.left > 8) {
              expect(
                _isLight(halo),
                isFalse,
                reason: 'ореол за краем на $ms мс: $halo',
              );
              expect(
                halo.r,
                greaterThan(halo.b + 0.05),
                reason: 'тёплый оранжевый ореол: $halo',
              );
            }
            expect(
              rim.r,
              greaterThan(rim.b),
              reason: 'кромка оранжевая на $ms мс: $rim',
            );
            expect(rim.a, 1);
            if (lastLeft != null) {
              expect(
                r.left,
                isNot(lastLeft),
                reason: 'форма двигается, и свечение вместе с ней',
              );
            }
            lastLeft = r.left;
          }
        },
      );

      testWidgets(
        '$name: после SH + 1200 мс свечения по краю ровно нет (пиксели вокруг формы чистые)',
        (tester) async {
          final frame = _frame(size, 1500);
          expect(frame.edge, 0);
          final image = await _renderCard(tester, size, 1500);
          final r = frame.background;
          final out = await _pixel(
            tester,
            image,
            Offset(r.left + r.width / 2, r.top - 5),
          );
          expect(_isLight(out), isTrue, reason: '$out');
        },
      );
    }
  });

  group('вызовы холста: ореол под формой, кромка поверх', () {
    for (final size in _sizes) {
      for (final ms in <double>[160, 250, 400, 700]) {
        testWidgets(
          '${size.width.toInt()} × ${size.height.toInt()}, $ms мс: ореол = форма + распространение с размытием и alpha, кромка = форма внутрь 3 pt',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final frame = _frame(size, ms);
            final card = _cardFor(size);
            final stage = HeroStage()
              ..reveal.value = frame.openSeconds
              ..bloom.value = BloomPaint(
                rect: frame.background,
                radius: frame.backgroundRadius,
                edge: frame.edge,
              );
            await tester.pumpWidget(
              MaterialApp(
                home: Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(card.left, card.top, 0, 0),
                    child: SizedBox(
                      width: card.width,
                      child: OverviewHeroCard(
                        section: const Section<Highlights>(
                          data: Highlights.none,
                        ),
                        companyName: 'Тест',
                        stage: stage,
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            final bloom = find.byWidgetPredicate(
              (w) =>
                  w is CustomPaint &&
                  w.painter.runtimeType.toString() == '_BloomBackground',
            );
            final local = frame.background.shift(-card.topLeft);
            final rrect = RRect.fromRectAndRadius(
              local,
              Radius.circular(frame.backgroundRadius),
            );
            final halo = haloAt(frame.edge);
            final spread = rrect.inflate(halo.spread);
            bool close(Rect a, Rect b) =>
                (a.left - b.left).abs() < 0.01 &&
                (a.top - b.top).abs() < 0.01 &&
                (a.right - b.right).abs() < 0.01 &&
                (a.bottom - b.bottom).abs() < 0.01;
            // ореол: заливка со `MaskFilter` (σ = размытие / 2), цвет оранжевый с alpha ореола, ПОД формой (раньше круга свечений)
            expect(
              tester.renderObject(bloom),
              paints
                ..something((method, args) {
                  if (method != #drawRRect) return false;
                  final r = args[0] as RRect;
                  final paint = args[1] as Paint;
                  return close(r.outerRect, spread.outerRect) &&
                      (r.tlRadiusX - spread.tlRadiusX).abs() < 0.01 &&
                      paint.maskFilter != null &&
                      paint.style == PaintingStyle.fill &&
                      (paint.color.a - halo.alpha).abs() < 0.01 &&
                      paint.color.r > paint.color.b;
                })
                ..circle() // свечения фона формы рисуются после ореола (форма поверх него)
                ..something((method, args) {
                  if (method != #drawRRect) return false;
                  final r = args[0] as RRect;
                  final paint = args[1] as Paint;
                  final inner = rrect.deflate(1.5);
                  return close(r.outerRect, inner.outerRect) &&
                      paint.style == PaintingStyle.stroke &&
                      (paint.strokeWidth - 3).abs() < 1e-9 &&
                      (paint.color.a - rimAlphaAt(frame.edge)).abs() < 0.01 &&
                      paint.color.r > paint.color.b;
                }),
              reason: 'ореол, свечения формы, кромка, в этом порядке',
            );
          },
        );
      }
    }
  });

  group('охрана по исходникам', () {
    const files = [
      'lib/app/brand/collapse_timeline.dart',
      'lib/features/auth/ui/intro/intro_painter.dart',
      'lib/features/overview/ui/hero_card.dart',
      'lib/app/brand/brand_motion.dart',
      'lib/app/brand/hero_stage.dart',
    ];

    String code(String f) =>
        File(f)
            .readAsLinesSync()
            .where((l) => !l.trimLeft().startsWith('//'))
            .join('\n');

    test('нет Color.lerp и смешивания янтарного с бирюзовым в коде фигуры', () {
      for (final f in files) {
        expect(code(f).contains('Color.lerp'), isFalse, reason: f);
        expect(code(f).contains('Color.alphaBlend'), isFalse, reason: f);
      }
    });

    test('нет капсулы, капли, осколка, следа, искр, вспышки и посадки', () {
      final banned = RegExp(
        r'capsule|Capsule|collapseDrop|dropVisible|dropCenter|ShardPath|TrailPool|collapseTrail|collapseSpark|sparkAt|shineAt|collapseShine|plateSpring|plateVisible|collapseStrip|collapseBloom|\bflash\b|landingSeconds|collapseLandingPop',
      );
      for (final f in files) {
        final m = banned.firstMatch(code(f));
        expect(m, isNull, reason: '$f: ${m?.group(0)}');
      }
    });

    test('форма непрозрачна: alpha заливки 1 на каждом кадре (поле кадра), заливку не смешивают', () {
      for (final size in _sizes) {
        for (var ms = 0.0; ms <= 2000; ms += 16) {
          expect(_frame(size, ms).fillAlpha, 1);
        }
      }
    });
  });
}
