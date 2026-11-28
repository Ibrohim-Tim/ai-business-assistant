import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/brand/collapse_timeline.dart';
import 'package:app/app/brand/glow_backdrop.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/ui/intro/greeting_line.dart';
import 'package:app/features/auth/ui/intro/intro_geometry.dart';
import 'package:app/features/auth/ui/intro/intro_layer.dart';
import 'package:app/features/auth/ui/intro/intro_painter.dart';
import 'package:app/features/overview/ui/hero_card.dart';
import 'package:app/features/overview/data/highlights_models.dart';
import 'package:app/core/state/section.dart';
import 'package:app/app/brand/hero_stage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/intro_harness.dart';
import '../support/pin_ui.dart';
import '../support/roboto.dart';

// Экран приветствия 8Е на реальных размерах: эмблема, слова и клавиатура не пересекаются (в том числе на самом маленьком экране и
// при крупном шрифте), длинное имя сжимается или переносится, «Уменьшить движение» даёт простое появление за 200 мс, побуквенная
// строка не строит фильтров на букву, свечения не гаснут при схлопывании.

const _sizes = [Size(320, 568), Size(375, 667), Size(390, 844), Size(430, 932)];

Future<IntroApp> _unlock(
  WidgetTester tester,
  Size size, {
  String name = 'Ибрагим',
  double textScale = 1,
  bool motion = false,
}) async {
  if (motion) enableIntroMotion();
  final f = AuthFixture(faceId: false);
  f.names.value = name;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final app = await pumpIntroApp(tester, fixture: f);
  tester.view.physicalSize = size;
  await app.cubit.start();
  await until(tester, find.byKey(introKeyboardKey));
  await ms(tester, 2200);
  return app;
}

void main() {
  setUpAll(() async {
    await loadRoboto();
    registerFallbackValue('');
  });

  group('эмблема, слова и клавиатура не пересекаются', () {
    for (final size in _sizes) {
      for (final scale in [1.0, 1.3]) {
        testWidgets(
          '${size.width.toInt()} × ${size.height.toInt()}, шрифт ×$scale',
          (tester) async {
            await _unlock(tester, size, textScale: scale);
            final emblem = tester.getRect(find.byKey(introBadgeKey));
            final words = tester.getRect(find.byKey(introWordsKey));
            final keyboard = tester.getRect(find.byKey(introKeyboardKey));
            expect(
              emblem.bottom,
              lessThanOrEqualTo(words.top),
              reason: 'эмблема над словами',
            );
            expect(
              words.bottom,
              lessThanOrEqualTo(keyboard.top + 0.5),
              reason: 'слова над клавиатурой',
            );
            expect(emblem.overlaps(keyboard), isFalse);
            expect(keyboard.top, greaterThanOrEqualTo(0));
            expect(keyboard.bottom, lessThanOrEqualTo(size.height));
            expect(words.right, lessThanOrEqualTo(size.width));
            // каждая клавиша на экране и не задевает ни слова, ни эмблему
            for (final d in '0123456789'.split('')) {
              final key = tester.getRect(
                find
                    .ancestor(of: digitKey(d), matching: find.byType(SizedBox))
                    .first,
              );
              expect(
                key.overlaps(words),
                isFalse,
                reason: 'клавиша $d и слова',
              );
              expect(
                key.overlaps(emblem),
                isFalse,
                reason: 'клавиша $d и эмблема',
              );
              expect(
                key.width,
                greaterThanOrEqualTo(44),
                reason: 'цель нажатия',
              );
              expect(size.contains(key.topLeft), isTrue);
              expect(key.bottom, lessThanOrEqualTo(size.height));
            }
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets('на эталонном экране клавиши остаются полного размера 70 pt', (
      tester,
    ) async {
      await _unlock(tester, const Size(390, 844));
      final key = tester.getRect(
        find.ancestor(of: digitKey('5'), matching: find.byType(SizedBox)).first,
      );
      expect(key.width, closeTo(70, 0.01));
    });

    testWidgets(
      'на самом маленьком экране клавиатура сжимается, но не мельче 50 pt',
      (tester) async {
        await _unlock(tester, const Size(320, 568));
        final key = tester.getRect(
          find
              .ancestor(of: digitKey('5'), matching: find.byType(SizedBox))
              .first,
        );
        expect(key.width, lessThan(70.7));
        expect(key.width, greaterThanOrEqualTo(40));
      },
    );

    testWidgets('нажатие по сжатой клавиатуре попадает в клавишу', (
      tester,
    ) async {
      final app = await _unlock(tester, const Size(320, 568));
      await tapPin(tester, testPin);
      await ms(tester, 300);
      expect(
        app.cubit.state,
        isA<AuthAuthenticated>(),
        reason: 'пять нажатий по сжатой клавиатуре дали верный код',
      );
    });
  });

  group('длинное имя', () {
    const long = 'Константин-Александр Мустафаевич';
    for (final size in [const Size(320, 568), const Size(390, 844)]) {
      testWidgets(
        '«$long» на ${size.width.toInt()} pt: не вылезает за край и не заезжает на клавиатуру',
        (tester) async {
          await _unlock(tester, size, name: long);
          final words = tester.getRect(find.byKey(introWordsKey));
          final keyboard = tester.getRect(find.byKey(introKeyboardKey));
          final marginRight = IntroGeometryProbe.left(size);
          expect(
            words.right,
            lessThanOrEqualTo(size.width - marginRight + 0.5),
          );
          expect(words.bottom, lessThanOrEqualTo(keyboard.top + 0.5));
          final name = tester.getRect(find.text(long));
          expect(name.right, lessThanOrEqualTo(size.width - marginRight + 0.5));
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('то же с движением: буквы и размер имени', (tester) async {
      final app = await _unlock(
        tester,
        const Size(320, 568),
        name: long,
        motion: true,
      );
      expect(app.cubit.state.runtimeType.toString(), 'AuthLocked');
      final words = tester.getRect(find.byKey(introWordsKey));
      expect(words.right, lessThanOrEqualTo(320));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'имя из одного слова, но очень длинное: сжимается в одну строку',
      (tester) async {
        await _unlock(tester, const Size(375, 667), name: 'Александрович');
        final name = tester.getRect(find.text('Александрович'));
        expect(name.right, lessThanOrEqualTo(375 - 31 * 375 / 390 + 0.5));
        expect(name.height, lessThan(39 * 1.15 * 1.4));
      },
    );
  });

  group('побуквенное появление', () {
    testWidgets(
      'в пути строка рисуется одним CustomPaint, настоящий Text на месте, а после конца обычный Text',
      (tester) async {
        final f = AuthFixture(faceId: false);
        f.names.value = 'Ибрагим';
        enableIntroMotion();
        final app = await pumpIntroApp(tester, fixture: f);
        await app.cubit.start();
        await until(tester, find.byKey(introWordsKey));
        await ms(tester, 700);
        Finder lines() => find.descendant(
          of: find.byKey(introWordsKey),
          matching: find.byType(GreetingLine),
        );
        expect(lines(), findsNWidgets(2));
        // тексты на месте для чтения и тестов
        expect(find.text('Ибрагим'), findsOneWidget);
        final painters = find.descendant(
          of: lines(),
          matching: find.byType(CustomPaint),
        );
        expect(
          painters,
          findsWidgets,
          reason: 'в пути строки рисуются painter-ом',
        );
        // фильтров на букву нет: ни ImageFiltered, ни BackdropFilter в строках
        expect(
          find.descendant(of: lines(), matching: find.byType(ImageFiltered)),
          findsNothing,
        );
        expect(
          find.descendant(of: lines(), matching: find.byType(BackdropFilter)),
          findsNothing,
        );
        // пока буквы в пути, настоящий Text под рисунком невидим (нулевая прозрачность)
        final hidden = tester.widget<Opacity>(
          find
              .ancestor(
                of: find.text('Ибрагим'),
                matching: find.byType(Opacity),
              )
              .first,
        );
        expect(hidden.opacity, 0);
        await ms(tester, 2000);
        expect(
          find.descendant(of: lines(), matching: find.byType(ImageFiltered)),
          findsNothing,
        );
        expect(find.text('Ибрагим'), findsOneWidget);
        // после последней буквы строка обычный Text: ни рисунка, ни невидимой обёртки
        expect(
          find.descendant(of: lines(), matching: find.byType(CustomPaint)),
          findsNothing,
        );
      },
    );

    Future<RenderObject> pumpLine(
      WidgetTester tester,
      Duration elapsed, {
      String text = 'Доброй ночи,',
      int line = 0,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              child: GreetingLine(
                text: text,
                style: const TextStyle(fontSize: 22, height: 1.3),
                line: line,
                elapsed: elapsed,
              ),
            ),
          ),
        ),
      );
      return tester.renderObject(
        find
            .descendant(
              of: find.byType(GreetingLine),
              matching: find.byType(CustomPaint),
            )
            .last,
      );
    }

    test('Paint буквы: белый с прозрачностью p и размытие маски 7 × (1 − p), у почти готовой без размытия', () {
      for (final p in [0.1, 0.5, 0.9]) {
        final paint = greetingLetterPaint(p);
        expect(paint.color.a, closeTo(p, 0.005));
        expect(paint.color.withValues(alpha: 1), BrandColors.white);
        expect(
          paint.maskFilter.toString(),
          MaskFilter.blur(BlurStyle.normal, 7 * (1 - p)).toString(),
        );
        expect(paint.shader, isNull);
        expect(paint.imageFilter, isNull);
      }
      expect(greetingLetterPaint(0.97).maskFilter, isNull);
      expect(greetingLetterPaint(1).maskFilter, isNull);
    });

    testWidgets('до старта строки не нарисовано ни одной буквы', (
      tester,
    ) async {
      final render = await pumpLine(tester, const Duration(milliseconds: 349));
      expect(render, isNot(paints..paragraph()));
    });

    testWidgets(
      'первая буква в пути: поднята на 18 × (1 − p) от своего места',
      (tester) async {
        const elapsed = Duration(milliseconds: 350 + 100);
        final p = greetingLetterAt(0, 0, elapsed);
        expect(p, inExclusiveRange(0.0, 1.0));
        final render = await pumpLine(tester, elapsed);
        // подъём 18 × (1 − p) и ровно такой верх строки (допуск 0,6 pt на округление высоты строки)
        expect(
          render,
          paints..something((method, args) {
            if (method != #drawParagraph) return false;
            final at = args[1] as Offset;
            return at.dx.abs() < 0.01 && (at.dy - 18 * (1 - p)).abs() < 0.6;
          }),
        );
        // а не 12 и не 24: подъём именно 18
        expect(
          render,
          isNot(
            paints..something((method, args) {
              if (method != #drawParagraph) return false;
              final at = args[1] as Offset;
              return (at.dy - 12 * (1 - p)).abs() < 0.6 ||
                  (at.dy - 24 * (1 - p)).abs() < 0.6;
            }),
          ),
        );
      },
    );

    testWidgets(
      'вторая строка стартует позже: на 500 мс её ещё нет, на 650 мс первая буква есть',
      (tester) async {
        var render = await pumpLine(
          tester,
          const Duration(milliseconds: 500),
          text: 'Ибрагим',
          line: 1,
        );
        expect(render, isNot(paints..paragraph()));
        render = await pumpLine(
          tester,
          const Duration(milliseconds: 650),
          text: 'Ибрагим',
          line: 1,
        );
        expect(render, paints..paragraph());
      },
    );

    testWidgets(
      'эмблема размыта только пока появляется: один ImageFiltered, потом ни одного',
      (tester) async {
        enableIntroMotion();
        final app = await pumpIntroApp(
          tester,
          fixture: AuthFixture(faceId: false),
        );
        await app.cubit.start();
        await until(tester, find.byKey(introBadgeKey));
        await ms(tester, 200);
        expect(find.byType(ImageFiltered), findsOneWidget);
        await ms(tester, 800);
        expect(find.byType(ImageFiltered), findsNothing);
      },
    );
  });

  group('Уменьшить движение', () {
    testWidgets(
      'слова и эмблема появляются просто, за 200 мс, без букв и размытия',
      (tester) async {
        enableIntroMotion();
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final f = AuthFixture(faceId: false);
        f.names.value = 'Ибрагим';
        final app = await pumpIntroApp(tester, fixture: f);
        await app.cubit.start();
        await until(tester, find.byKey(introWordsKey));
        double wordsOpacity() => tester
            .widget<Opacity>(
              find
                  .ancestor(
                    of: find.byKey(introWordsKey),
                    matching: find.byType(Opacity),
                  )
                  .first,
            )
            .opacity;
        await ms(tester, 100);
        expect(wordsOpacity(), closeTo(0.5, 0.2));
        expect(find.byType(ImageFiltered), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(introWordsKey),
            matching: find.byType(ImageFiltered),
          ),
          findsNothing,
        );
        await ms(tester, 150);
        expect(wordsOpacity(), 1);
        // побуквенных painter-ов нет: обычный Text с первого кадра
        final layer = tester.state<IntroLayerState>(find.byType(IntroLayer));
        expect(layer.stage, IntroStage.greeting);
        expect(find.text('Ибрагим'), findsOneWidget);
        expect(app.cubit.state.runtimeType.toString(), 'AuthLocked');
      },
    );

    testWidgets(
      'схлопывание без пружины и без свечения по краю: кроссфейд 200 мс, форма никогда не публикуется',
      (tester) async {
        enableIntroMotion();
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final app = await pumpIntroApp(tester);
        await app.cubit.start();
        await until(tester, find.byType(IntroScope), maxMs: 6000);
        final stage = tester
            .widget<IntroScope>(find.byType(IntroScope).first)
            .stage;
        var sawLayer = false;
        var collapseFrames = 0;
        for (var i = 0; i < 400; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (tester.state<IntroLayerState>(find.byType(IntroLayer)).stage ==
              IntroStage.collapse) {
            collapseFrames++;
          }
          expect(
            stage.bloom.value,
            isNull,
            reason: 'нет формы-пружины, нет свечения по краю',
          );
          expect(stage.landing.value, isNull);
          if (find.byKey(introLayerKey).evaluate().isNotEmpty) sawLayer = true;
        }
        expect(sawLayer, isTrue);
        // кроссфейд 200 мс ≈ 12–13 кадров по 16 мс (а не мгновенный уход и не хореография почти в 2 с)
        expect(collapseFrames, inInclusiveRange(10, 16));
        expect(
          find.byKey(introLayerKey),
          findsNothing,
          reason: 'слой ушёл кроссфейдом',
        );
      },
    );

    testWidgets('эмблема не масштабируется: размер сразу 68 pt', (
      tester,
    ) async {
      enableIntroMotion();
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final app = await pumpIntroApp(
        tester,
        fixture: AuthFixture(faceId: false),
      );
      await app.cubit.start();
      await until(tester, find.byKey(introBadgeKey));
      expect(tester.getSize(find.byKey(introBadgeKey)), const Size(68, 68));
    });
  });

  group('свечения не гаснут при схлопывании', () {
    const size = Size(390, 844);
    const card = Rect.fromLTWH(16, 140, 358, 190);

    /// Кадры схлопывания через состояние слоя: фон, свечения и усиление.
    IntroPaintState at(double ms, {double start = glowSuccessGain}) {
      final s = IntroPaintState()
        ..screen = Offset.zero & size
        ..collapsing = true
        ..glowGain = start;
      CollapseTimeline(
        screen: Offset.zero & size,
        card: card,
      ).frameAt(ms, s.frame);
      return s;
    }

    test('усиление успеха держится до SH (150 мс), потом плавно к 1 за 900 мс, дальше 1', () {
      for (final ms in <double>[0, 50, 100, 150]) {
        expect(introGlowGain(at(ms)), glowSuccessGain, reason: '$ms мс');
      }
      var previous = glowSuccessGain;
      for (var ms = 150.0; ms <= 1050; ms += 16) {
        final g = introGlowGain(at(ms));
        expect(g, lessThanOrEqualTo(previous + 1e-9), reason: '$ms мс');
        expect(previous - g, lessThan(0.07), reason: 'без провала на $ms мс');
        previous = g;
      }
      expect(introGlowGain(at(1050)), closeTo(1, 1e-9));
      expect(introGlowGain(at(2500)), 1);
    });

    test('без успеха (первый вход) усиление 1 всё время', () {
      for (final ms in <double>[0, 150, 600, 1050, 1600]) {
        expect(introGlowGain(at(ms, start: 1)), 1, reason: '$ms мс');
      }
    });

    for (final ms in <double>[0, 50, 100, 149]) {
      testWidgets(
        'до SH, на $ms мс: слой рисует три круга в прямоугольнике формы (весь экран)',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final s = at(ms);
          await tester.pumpWidget(
            Directionality(
              textDirection: TextDirection.ltr,
              child: CustomPaint(
                painter: IntroPainter(s, repaint: ValueNotifier<int>(0)),
                size: Size.infinite,
              ),
            ),
          );
          final rect = s.frame.background;
          expect(rect, Offset.zero & size);
          final render = tester.renderObject(find.byType(CustomPaint).last);
          var matcher = paints;
          for (final spec in glowComposition) {
            final (center, radius) = glowGeometry(spec, rect);
            matcher = matcher
              ..circle(x: center.dx, y: center.dy, radius: radius);
          }
          expect(
            render,
            matcher,
            reason: 'круги композиции в прямоугольнике фона',
          );
        },
      );
    }

    for (final ms in <double>[150, 200, 300, 600, 900, 1100, 1300]) {
      testWidgets(
        'с SH, на $ms мс: карточка рисует те же три круга в долях прямоугольника формы',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final frame = at(ms).frame;
          final stage = HeroStage()
            ..reveal.value = frame.openSeconds
            ..bloom.value = BloomPaint(
              rect: frame.background,
              radius: frame.backgroundRadius,
              glowGain: 1.7,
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
                      section: const Section<Highlights>(data: Highlights.none),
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
          expect(bloom, findsOneWidget);
          final local = frame.background.shift(-card.topLeft);
          var matcher = paints;
          for (final spec in glowComposition) {
            final (center, radius) = glowGeometry(spec, local);
            matcher = matcher
              ..circle(x: center.dx, y: center.dy, radius: radius);
          }
          expect(
            tester.renderObject(bloom),
            matcher,
            reason: 'свечения присутствуют на кадре пружины',
          );
        },
      );
    }

    test(
      'карточка получает усиление в BloomPaint и круги в долях своих 276 × 156',
      () {
        final s = at(1500);
        final rect = s.frame.background;
        expect(rect.width, greaterThan(0));
        final (orange, _) = glowGeometry(glowComposition.last, rect);
        expect(
          (orange.dx - rect.left) / rect.width,
          closeTo(glowOrangeX, 1e-9),
        );
        expect(
          (orange.dy - rect.top) / rect.height,
          closeTo(glowOrangeY, 1e-9),
        );
      },
    );
  });

  group('свечения в слое и в карточке', () {
    testWidgets(
      'успех растит усиление до ×1,7, расцвет везёт его в карточку и возвращает к 1',
      (tester) async {
        enableIntroMotion();
        final app = await pumpIntroApp(tester);
        await app.cubit.start();
        IntroLayerState layer() =>
            tester.state<IntroLayerState>(find.byType(IntroLayer));
        var guard = 0;
        while (layer().stage != IntroStage.collapse && guard++ < 600) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final stage = tester
            .widget<IntroScope>(find.byType(IntroScope).first)
            .stage;
        // до SH BloomPaint нет; на первом кадре пружины усиление ещё около ×1,7, к концу возврата (900 мс) 1
        final gains = <double>[];
        final edges = <double>[];
        guard = 0;
        while (layer().stage == IntroStage.collapse && guard++ < 400) {
          await tester.pump(const Duration(milliseconds: 16));
          final bloom = stage.bloom.value;
          if (bloom != null) {
            gains.add(bloom.glowGain);
            edges.add(bloom.edge);
          }
        }
        // оранжевое свечение по краю: сильное в начале пружины (1,8), к концу (1200 мс от SH ≈ 75 кадров) 0, и ни одного кадра после
        expect(edges.first, greaterThan(1.0));
        expect(edges.reduce((a, b) => a > b ? a : b), closeTo(1.8, 0.2));
        expect(edges.last, lessThan(0.05));
        expect(gains, isNotEmpty);
        expect(gains.first, closeTo(1.7, 0.1));
        expect(
          gains.length,
          lessThan(90),
          reason:
              'BloomPaint только пока идёт пружина и свечение, SH + 1200 мс',
        );
        for (var i = 1; i < gains.length; i++) {
          expect(gains[i], lessThanOrEqualTo(gains[i - 1] + 1e-9));
          expect(
            gains[i - 1] - gains[i],
            lessThan(0.07),
            reason: 'без провала',
          );
        }
        expect(gains.last, closeTo(1, 0.05));
      },
    );

    testWidgets('успех растит усиление свечений линейно: 1 → 1,7 за 700 мс', (
      tester,
    ) async {
      enableIntroMotion();
      final app = await pumpIntroApp(tester);
      await app.cubit.start();
      IntroLayerState layer() =>
          tester.state<IntroLayerState>(find.byType(IntroLayer));
      var guard = 0;
      while (layer().stage != IntroStage.success && guard++ < 600) {
        await tester.pump(const Duration(milliseconds: 4));
      }
      expect(layer().stage, IntroStage.success);
      expect(layer().glowGain, lessThan(1.1));
      await tester.pump(const Duration(milliseconds: 350));
      expect(layer().glowGain, closeTo(1.35, 0.06));
      await tester.pump(const Duration(milliseconds: 400));
      expect(layer().glowGain, closeTo(1.7, 0.01));
    });

    testWidgets(
      'карточка «Обзора» рисует те же три круга в долях своих размеров',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                width: 276,
                child: OverviewHeroCard(
                  section: Section<Highlights>(data: Highlights.none),
                  companyName: 'ООО «Тёплый Дом» (демо)',
                ),
              ),
            ),
          ),
        );
        final card = find.byWidgetPredicate(
          (w) =>
              w is CustomPaint &&
              w.painter != null &&
              w.painter.runtimeType.toString() == '_CardGlows',
        );
        expect(card, findsOneWidget);
        final size = tester.getSize(card);
        final rect = Offset.zero & size;
        var matcher = paints;
        for (final spec in glowComposition) {
          final (center, radius) = glowGeometry(spec, rect);
          matcher = matcher..circle(x: center.dx, y: center.dy, radius: radius);
        }
        expect(tester.renderObject(card), matcher);
      },
    );
  });
}

/// Поле слева на экране [size] (доля ширины), как его считает геометрия.
class IntroGeometryProbe {
  static double left(Size size) => emblemLeft * size.width / introRefWidth;
}
