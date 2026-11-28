import 'package:app/app/brand/collapse_timeline.dart';
import 'package:app/app/brand/hero_stage.dart';
import 'package:app/features/auth/ui/intro/intro_layer.dart';
import 'package:app/features/auth/ui/intro/intro_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../support/intro_harness.dart';
import '../support/roboto.dart';

// Передача формы схлопывания (8К, пункт 1): на КАЖДОМ кадре от успеха до конца схлопывания бирюзовую непрозрачную форму рисует ровно один
// владелец (слой приветствия до передачи, карточка «Обзора» после), её прямоугольник совпадает с таймлайном ±1 pt, под центром формы
// никогда не светлый фон. На записи первый кадр сжатия был без формы: слой уже перестал рисовать, а его кадр ещё не был посчитан.

const _sizes = [Size(390, 844), Size(402, 874)];

/// Прямоугольники всех клипов формы (`clipRRect`), которые сделал [render] при отрисовке.
List<RRect> _clips(RenderObject render) {
  final clips = <RRect>[];
  final probe = paints
    ..something((method, args) {
      if (method == #clipRRect) clips.add(args[0] as RRect);
      return false;
    });
  // предикат никогда не срабатывает: матчер «не рисует» проходит, а список клипов собран
  expect(render, isNot(probe));
  return clips;
}

double _opacityAbove(WidgetTester tester, Finder of) {
  var v = 1.0;
  for (final e
      in find.ancestor(of: of, matching: find.byType(Opacity)).evaluate()) {
    v *= (e.widget as Opacity).opacity;
  }
  return v;
}

Finder _overlayPaint() => find.byWidgetPredicate(
  (w) => w is CustomPaint && w.painter is IntroPainter,
);

Finder _cardPaint() => find.byWidgetPredicate(
  (w) =>
      w is CustomPaint &&
      w.painter.runtimeType.toString() == '_BloomBackground',
);

/// Обычный фон карточки (свечения поверх градиента): после конца свечения по краю форму рисует он (8Л).
Finder _cardGlows() => find.byWidgetPredicate(
  (w) => w is CustomPaint && w.painter.runtimeType.toString() == '_CardGlows',
);

void main() {
  setUpAll(() async {
    await loadRoboto();
    registerFallbackValue('');
  });

  for (final size in _sizes) {
    testWidgets(
      '${size.width.toInt()} × ${size.height.toInt()}: на каждом кадре схлопывания форму рисует ровно один владелец, прямоугольник по таймлайну ±1 pt',
      (tester) async {
        enableIntroMotion();
        final app = await pumpIntroApp(tester);
        tester.view.physicalSize = size;
        await app.cubit.start();
        IntroLayerState layer() =>
            tester.state<IntroLayerState>(find.byType(IntroLayer));
        var guard = 0;
        while (layer().stage != IntroStage.collapse && guard++ < 800) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(layer().stage, IntroStage.collapse);
        HeroStage stage() =>
            tester.widget<IntroScope>(find.byType(IntroScope).first).stage;
        var frames = 0;
        var cardFrames = 0;
        var layerFrames = 0;
        Rect? card;
        while (layer().stage == IntroStage.collapse && frames < 400) {
          final ms = layer().collapseMs;
          if (find.byKey(stage().cardKey).evaluate().isNotEmpty) {
            card = tester.getRect(find.byKey(stage().cardKey));
          }
          final overlay = _overlayPaint().evaluate().isEmpty
              ? <RRect>[]
              : _clips(tester.renderObject(_overlayPaint()));
          final cardClips = _cardPaint().evaluate().isNotEmpty
              ? _clips(tester.renderObject(_cardPaint()))
              : _cardGlows().evaluate().isNotEmpty
              ? _clips(tester.renderObject(_cardGlows()))
              : <RRect>[];
          // 8Л: с конца свечения по краю карточка рисует обычный фон, и слой формы поверх её содержимого не рисует ни на одном кадре
          if (ms >= CollapseMoments.edgeEnd) {
            expect(
              overlay,
              isEmpty,
              reason:
                  'кадр ${ms.toStringAsFixed(0)} мс: слой закрыл бы содержимое карточки',
            );
          }
          // без последнего кадра: на нём слой уже ушёл, а карточка рисует обычный фон
          if (card != null && ms >= 0) {
            final owners = overlay.length + cardClips.length;
            expect(
              owners,
              1,
              reason:
                  'кадр ${ms.toStringAsFixed(0)} мс: слой ${overlay.length}, карточка ${cardClips.length}',
            );
            final expected = CollapseFrame();
            CollapseTimeline(
              screen: Offset.zero & size,
              card: card,
            ).frameAt(ms, expected);
            final drawn = (overlay + cardClips).single.outerRect;
            final shift = cardClips.isNotEmpty ? card.topLeft : Offset.zero;
            final global = drawn.shift(shift);
            if (ms < 1350) {
              expect(
                (global.left - expected.background.left).abs(),
                lessThanOrEqualTo(1),
                reason: 'левый край на ${ms.toStringAsFixed(0)} мс',
              );
              expect(
                (global.top - expected.background.top).abs(),
                lessThanOrEqualTo(1),
                reason: 'верх на ${ms.toStringAsFixed(0)} мс',
              );
              expect(
                (global.width - expected.background.width).abs(),
                lessThanOrEqualTo(1),
                reason: 'ширина на ${ms.toStringAsFixed(0)} мс',
              );
              expect(
                (global.height - expected.background.height).abs(),
                lessThanOrEqualTo(1),
                reason: 'высота на ${ms.toStringAsFixed(0)} мс',
              );
            }
            if (overlay.isNotEmpty) {
              layerFrames++;
              expect(
                _opacityAbove(tester, _overlayPaint()),
                1,
                reason: 'форма слоя непрозрачна на ${ms.toStringAsFixed(0)} мс',
              );
            } else {
              cardFrames++;
            }
          }
          await tester.pump(const Duration(milliseconds: 16));
          frames++;
        }
        expect(layerFrames, greaterThan(0), reason: 'до SH форму рисует слой');
        expect(
          cardFrames,
          greaterThan(30),
          reason: 'с SH форму рисует карточка',
        );
      },
    );
  }

  testWidgets(
    '«Уменьшить движение»: слой рисует форму (весь экран) на каждом кадре кроссфейда, первый кадр полной непрозрачности, дальше только затухание',
    (tester) async {
      enableIntroMotion();
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final app = await pumpIntroApp(tester);
      await app.cubit.start();
      IntroLayerState layer() =>
          tester.state<IntroLayerState>(find.byType(IntroLayer));
      var guard = 0;
      while (layer().stage != IntroStage.collapse && guard++ < 800) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(layer().stage, IntroStage.collapse);
      var previous = 2.0;
      var frames = 0;
      var firstOpacity = 0.0;
      while (layer().stage == IntroStage.collapse && frames < 100) {
        final clips = _clips(tester.renderObject(_overlayPaint()));
        expect(clips, hasLength(1), reason: 'кадр $frames: форма есть');
        expect(
          clips.single.outerRect,
          const Offset(0, 0) & const Size(390, 844),
        );
        final opacity = _opacityAbove(tester, _overlayPaint());
        if (frames == 0) firstOpacity = opacity;
        expect(
          opacity,
          lessThanOrEqualTo(previous + 1e-9),
          reason: 'кадр $frames: только затухание',
        );
        previous = opacity;
        await tester.pump(const Duration(milliseconds: 16));
        frames++;
      }
      expect(
        firstOpacity,
        greaterThan(0.9),
        reason: 'первый кадр кроссфейда не пустой',
      );
      expect(frames, inInclusiveRange(10, 16), reason: 'кроссфейд 200 мс');
    },
  );

  group('блоки «Обзора» и форма (пункт 2)', () {
    for (final size in _sizes) {
      testWidgets(
        '${size.width.toInt()} × ${size.height.toInt()}: на каждом кадре блок под карточкой невидим, пока нижний край формы ниже его верха минус 8 pt; к концу все блоки видны',
        (tester) async {
          enableIntroMotion();
          final app = await pumpIntroApp(tester);
          tester.view.physicalSize = size;
          await app.cubit.start();
          IntroLayerState layer() =>
              tester.state<IntroLayerState>(find.byType(IntroLayer));
          var guard = 0;
          while (layer().stage != IntroStage.collapse && guard++ < 800) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          HeroStage stage() =>
              tester.widget<IntroScope>(find.byType(IntroScope).first).stage;
          var frames = 0;
          var overlapFrames = 0;
          var seenGate = false;
          var seenTitle = false;
          while (layer().stage == IntroStage.collapse && frames < 400) {
            final form = stage().bloom.value;
            for (final e in find.byType(CascadeItem).evaluate()) {
              final item = e.widget as CascadeItem;
              if (item.index == 0) {
                // заголовок лежит выше карточки: затвору не подчиняется, проявляется по своему времени, пока форма ещё публикуется
                final opacity = find.descendant(
                  of: find.byWidget(item),
                  matching: find.byType(Opacity),
                );
                if (form != null &&
                    opacity.evaluate().isNotEmpty &&
                    tester.widget<Opacity>(opacity.first).opacity > 0.5) {
                  seenTitle = true;
                }
                continue;
              }
              final box = e.findRenderObject()! as RenderBox;
              final top = box.localToGlobal(Offset.zero).dy;
              final alpha = tester
                  .widget<Opacity>(
                    find
                        .descendant(
                          of: find.byWidget(item),
                          matching: find.byType(Opacity),
                        )
                        .first,
                  )
                  .opacity;
              if (form != null && form.rect.bottom > top - 8 + 1e-6) {
                overlapFrames++;
                expect(
                  alpha,
                  0,
                  reason:
                      'блок ${item.index} (верх $top) под формой (низ ${form.rect.bottom}) в кадре $frames',
                );
              }
              if (form != null && alpha > 0) seenGate = true;
            }
            await tester.pump(const Duration(milliseconds: 16));
            frames++;
          }
          await tester.pump(const Duration(milliseconds: 600));
          expect(
            overlapFrames,
            greaterThan(10),
            reason: 'форма действительно закрывала блоки',
          );
          expect(
            seenGate,
            isTrue,
            reason: 'блоки появляются, пока форма ещё публикуется',
          );
          expect(
            seenTitle,
            isTrue,
            reason: 'заголовок не под затвором: виден, пока форма публикуется',
          );
          for (final e in find.byType(CascadeItem).evaluate()) {
            final opacity = find.descendant(
              of: find.byWidget(e.widget),
              matching: find.byType(Opacity),
            );
            // после схлопывания обёртки проявления нет совсем (блок «как обычно»), либо прозрачность 1
            final alpha = opacity.evaluate().isEmpty
                ? 1.0
                : tester.widget<Opacity>(opacity.first).opacity;
            expect(
              alpha,
              1,
              reason:
                  'после схлопывания блок ${(e.widget as CascadeItem).index} виден',
            );
          }
        },
      );
    }

    test('формула затвора: 0 пока край формы ниже верха − 8, 1 при запасе 24, без формы 1', () {
      expect(CascadeItem.formGate(null, 400), 1);
      expect(CascadeItem.formGate(500, 400), 0);
      expect(CascadeItem.formGate(392.5, 400), 0);
      expect(CascadeItem.formGate(392, 400), 0);
      expect(CascadeItem.formGate(384, 400), closeTo(0.5, 1e-9));
      expect(CascadeItem.formGate(368, 400), 1);
      expect(CascadeItem.formGate(100, 400), 1);
    });
    testWidgets(
      'затвор на реальных размерах: до первой раскладки блок невидим, потом по положению',
      (tester) async {
        final stage = HeroStage()..reveal.value = 5;
        stage.bloom.value = const BloomPaint(
          rect: Rect.fromLTWH(0, 0, 100, 500),
          radius: 22,
        );
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: IntroScope(
              stage: stage,
              child: const Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: EdgeInsets.only(top: 400),
                  child: CascadeItem(
                    index: 1,
                    child: SizedBox(width: 100, height: 50),
                  ),
                ),
              ),
            ),
          ),
        );
        double alpha() => tester.widget<Opacity>(find.byType(Opacity)).opacity;
        expect(
          alpha(),
          0,
          reason: 'первая сборка: размера ещё нет, блок невидим, а не мигает',
        );
        // форма заканчивается на 500, верх блока 400: под формой
        stage.bloom.value = const BloomPaint(
          rect: Rect.fromLTWH(0, 0, 100, 450),
          radius: 22,
        );
        await tester.pump();
        expect(alpha(), 0, reason: 'низ формы 450 ниже верха блока 400 − 8');
        stage.bloom.value = const BloomPaint(
          rect: Rect.fromLTWH(0, 0, 100, 392),
          radius: 22,
        );
        await tester.pump();
        expect(alpha(), 0, reason: 'ровно на зазоре 8 ещё невидим');
        stage.bloom.value = const BloomPaint(
          rect: Rect.fromLTWH(0, 0, 100, 376),
          radius: 22,
        );
        await tester.pump();
        expect(
          alpha(),
          1,
          reason: 'выше на зазор + затухание (24 pt): виден полностью',
        );
        stage.bloom.value = null;
        await tester.pump();
        expect(alpha(), 1, reason: 'формы нет: виден');
      },
    );
  });
}
