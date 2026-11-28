import 'dart:async';

import 'package:app/app/brand/collapse_timeline.dart';
import 'package:app/app/brand/hero_stage.dart';
import 'package:app/core/format/money.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/auth/ui/intro/intro_layer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/intro_harness.dart';
import '../support/pin_ui.dart';
import '../support/roboto.dart';

// Хореография разблокировки с движением на поддельных часах: эффект успеха, пауза, схлопывание. Моменты считаются по константам из
// `brand_motion.dart`; допуск на кадр. Данные «Обзора» до начала расцвета не видны ни в одном кадре.

final String _amount = formatKopecks(150012345);

IntroLayerState _layer(WidgetTester tester) =>
    tester.state<IntroLayerState>(find.byType(IntroLayer));

/// Видимость элементов каскада «Обзора»: наибольшая прозрачность среди всех [CascadeItem] на экране (0, пока они скрыты; 1, если
/// обёртки приветствия нет).
double _cascadeOpacity(WidgetTester tester) {
  var best = 0.0;
  for (final item in find.byType(CascadeItem).evaluate()) {
    final opacity = find.descendant(
      of: find.byWidget(item.widget),
      matching: find.byType(Opacity),
    );
    final value = opacity.evaluate().isEmpty
        ? 1.0
        : tester.widget<Opacity>(opacity.first).opacity;
    if (value > best) best = value;
  }
  return best;
}

/// Итоговая прозрачность элемента: произведение прозрачностей всех `Opacity` над ним.
double _effectiveOpacity(WidgetTester tester, Finder of) {
  var value = 1.0;
  for (final o
      in find.ancestor(of: of, matching: find.byType(Opacity)).evaluate()) {
    value *= (o.widget as Opacity).opacity;
  }
  return value;
}

void main() {
  setUpAll(() async {
    await loadRoboto();
    registerFallbackValue('');
  });

  testWidgets(
    'Face ID: успех, пауза 750 мс, схлопывание; «Обзор» скрыт до расцвета',
    (tester) async {
      enableIntroMotion();
      final app = await pumpIntroApp(tester);
      await app.cubit.start();
      // запрос Face ID после первого кадра, успех, слой переходит к эффекту успеха
      var elapsed = 0;
      while (_layer(tester).stage != IntroStage.success && elapsed < 3000) {
        await ms(tester, 16);
        elapsed += 16;
      }
      expect(_layer(tester).stage, IntroStage.success);
      // успех: вспышка 700 мс и пауза 750 мс
      var t = 0;
      while (_layer(tester).stage == IntroStage.success && t < 3000) {
        await ms(tester, 16);
        t += 16;
      }
      expect(
        t,
        closeTo(1450, 40),
        reason: 'вспышка 700 мс и пауза 750 мс до схлопывания',
      );
      // схлопывание: «Обзор» не виден ни в одном кадре до SH и первого блока каскада (SH + 150 мс)
      var collapseMs = 0;
      var maxBefore = 0.0;
      var sawBloom = false;
      while (_layer(tester).stage == IntroStage.collapse && collapseMs < 5000) {
        final opacity = _cascadeOpacity(tester);
        if (collapseMs + 16 < CollapseMoments.springStart + 150) {
          if (opacity > maxBefore) maxBefore = opacity;
        } else if (collapseMs > CollapseMoments.springStart + 150 + 400) {
          sawBloom = sawBloom || opacity > 0;
        }
        await ms(tester, 16);
        collapseMs += 16;
      }
      expect(maxBefore, 0, reason: 'до расцвета «Обзор» скрыт');
      expect(
        sawBloom,
        isTrue,
        reason: 'после расцвета каскад показывает «Обзор»',
      );
      expect(
        collapseMs,
        closeTo(1870, 60),
        reason: 'всё схлопывание: ${CollapseMoments.end} мс',
      );
      expect(introLayer, findsNothing);
      expect(find.text(_amount), findsOneWidget);
      expect(_cascadeOpacity(tester), 1);
    },
  );

  testWidgets(
    'код: после пятой цифры точки зеленеют по очереди, клавиши уходят, затем схлопывание',
    (tester) async {
      enableIntroMotion();
      final app = await pumpIntroApp(
        tester,
        fixture: AuthFixture(faceId: false),
      );
      await app.cubit.start();
      await until(tester, find.byKey(introKeyboardKey));
      await ms(tester, 700);
      await tapPin(tester, testPin);
      // проверка кода идёт микрозадачами; ждём, пока слой перейдёт к успеху
      var spent = 0;
      while (_layer(tester).stage != IntroStage.success && spent < 800) {
        await ms(tester, 16);
        spent += 16;
      }
      expect(_layer(tester).stage, IntroStage.success);
      expect(find.byKey(const ValueKey('pin-dot-green-0')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('pin-dot-green-4')),
        findsNothing,
        reason: 'пятая позже на 4 × 70 мс',
      );
      await ms(tester, 300);
      for (var i = 0; i < 5; i++) {
        expect(find.byKey(ValueKey('pin-dot-green-$i')), findsOneWidget);
      }
      // клавиши ушли вниз и погасли
      await ms(tester, 300);
      expect(_effectiveOpacity(tester, digitKey('5')), lessThan(0.05));
    },
  );

  testWidgets('клавиатура выезжает волной: клавиши с шагом 35 мс', (
    tester,
  ) async {
    enableIntroMotion();
    final app = await pumpIntroApp(tester, fixture: AuthFixture(faceId: false));
    await app.cubit.start();
    await until(tester, find.byKey(introKeyboardKey));
    await ms(tester, 100);
    double alphaOf(String digit) => _effectiveOpacity(tester, digitKey(digit));
    expect(
      alphaOf('1'),
      greaterThan(alphaOf('0')),
      reason: 'первая клавиша выезжает раньше последней',
    );
    await ms(tester, 1000);
    expect(alphaOf('1'), 1.0);
    expect(alphaOf('0'), 1.0);
  });

  testWidgets(
    '«Уменьшить движение»: хореографии нет, плавная смена за 200 мс',
    (tester) async {
      enableIntroMotion();
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final app = await pumpIntroApp(tester);
      await app.cubit.start();
      var t = 0;
      while (introLayer.evaluate().isNotEmpty && t < 1500) {
        await ms(tester, 16);
        t += 16;
      }
      expect(introLayer, findsNothing);
      expect(
        t,
        lessThan(400),
        reason: 'плавная смена 200 мс вместо всей хореографии',
      );
      await until(tester, find.text(_amount));
      await untilGone(tester, introLayer);
      expect(_layer(tester).stage, IntroStage.off);
    },
  );

  testWidgets(
    'данные «Обзора» пришли поздно: слой ждёт не дольше introDataWaitMax после паузы успеха',
    (tester) async {
      enableIntroMotion();
      final slow = Completer<void>();
      final app = await pumpIntroApp(tester);
      when(() => app.overview.api.balance()).thenAnswer((_) async {
        await slow.future;
        throw StateError('нет данных');
      });
      await app.cubit.start();
      await until(tester, find.byKey(introWordsKey));
      var t = 0;
      while (_layer(tester).stage != IntroStage.waiting && t < 4000) {
        await ms(tester, 16);
        t += 16;
      }
      expect(_layer(tester).stage, IntroStage.waiting);
      var waited = 0;
      while (_layer(tester).stage == IntroStage.waiting && waited < 3000) {
        await ms(tester, 16);
        waited += 16;
      }
      expect(waited, closeTo(1200, 60));
      slow.complete();
      await untilGone(tester, introLayer);
    },
  );

  testWidgets(
    'возврат из фона во время схлопывания: слой начинается заново, суммы не мелькают',
    (tester) async {
      enableIntroMotion();
      final app = await pumpIntroApp(tester);
      await app.cubit.start();
      while (_layer(tester).stage != IntroStage.collapse) {
        await ms(tester, 16);
      }
      await ms(tester, 400);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      app.f.now = app.f.now.add(const Duration(minutes: 6));
      when(() => app.f.biometrics.authenticate(reason: any(named: 'reason')))
          .thenAnswer((_) => Completer<UnlockResult>().future);
      for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await ms(tester, 16);
      expect(app.cubit.state, isA<AuthLocked>());
      expect(find.text(_amount), findsNothing);
      expect(_layer(tester).stage, IntroStage.greeting);
    },
  );

  testWidgets('точки успеха зеленеют с шагом 70 мс', (tester) async {
    enableIntroMotion();
    final app = await pumpIntroApp(tester, fixture: AuthFixture(faceId: false));
    await app.cubit.start();
    await until(tester, find.byKey(introKeyboardKey));
    await ms(tester, 700);
    await tapPin(tester, testPin);
    var spent = 0;
    while (_layer(tester).stage != IntroStage.success && spent < 800) {
      await ms(tester, 4);
      spent += 4;
    }
    expect(_layer(tester).stage, IntroStage.success);
    green(int i) => find.byKey(ValueKey('pin-dot-green-$i')).evaluate().length;
    await ms(tester, 100);
    expect(green(1), 1, reason: 'вторая позеленела на 70 мс');
    expect(green(2), 0, reason: 'третья только на 140 мс');
    await ms(tester, 60);
    expect(green(2), 1);
    expect(green(4), 0, reason: 'пятая на 280 мс');
    await ms(tester, 150);
    expect(green(4), 1);
  });

  testWidgets(
    'медленный вход: ожидание данных не кончается, пока вход не завершён',
    (tester) async {
      enableIntroMotion();
      final slowMe = Completer<void>();
      final app = await pumpIntroApp(tester);
      when(() => app.f.api.me()).thenAnswer((_) async {
        await slowMe.future;
        return testProfile;
      });
      await app.cubit.start();
      await until(tester, find.byKey(introWordsKey));
      var t = 0;
      while (t < 5000) {
        await ms(tester, 50);
        t += 50;
      }
      expect(app.cubit.state, isNot(isA<AuthAuthenticated>()));
      expect(_layer(tester).stage, IntroStage.waiting);
      expect(find.text(_amount), findsNothing);
      slowMe.complete();
      await untilGone(tester, introLayer);
    },
  );

  testWidgets(
    'покрытие «Обзора» снимается с расцветом, сцена очищается в конце',
    (tester) async {
      enableIntroMotion();
      final app = await pumpIntroApp(tester);
      await app.cubit.start();
      while (_layer(tester).stage != IntroStage.collapse) {
        await ms(tester, 16);
      }
      final stage = tester
          .widget<IntroScope>(find.byType(IntroScope).first)
          .stage;
      expect(
        app.published.isEmpty || !app.published.last,
        isTrue,
        reason: 'до расцвета «Обзор» закрыт',
      );
      var t = 0;
      while (t < 1300) {
        await ms(tester, 16);
        t += 16;
      }
      expect(stage.reveal.value, isNotNull);
      expect(
        app.published.last,
        isTrue,
        reason: 'с расцвета данные видны: экран чувствительный',
      );
      await untilGone(tester, introLayer);
      expect(stage.reveal.value, isNull);
      expect(stage.landing.value, isNull);
      expect(stage.bloom.value, isNull);
    },
  );
}
