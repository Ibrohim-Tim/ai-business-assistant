import 'dart:async';

import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/auth/ui/intro/greeting_line.dart';
import 'package:app/features/auth/ui/intro/intro_layer.dart';
import 'package:app/features/auth/ui/splash_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/intro_harness.dart';
import '../support/pin_ui.dart';
import '../support/roboto.dart';

// Показ приветствия (8Ж, пункт 1): эмблема и слова стартуют, когда заставка закончилась и экран приветствия стал активен (t = 0
// показа), и НЕ зависят от Face ID, клавиатуры и системного диалога. Запрос Face ID уходит параллельно, через ≈ 500 мс. Успех раньше
// конца показа ждёт его конца. При провале клавиатура поднимается поверх уже показанных слов, слова не играют заново. На тёплом
// возврате то же. Имя выдуманное.

IntroLayerState _layer(WidgetTester tester) =>
    tester.state<IntroLayerState>(find.byType(IntroLayer));

Future<void> _step(WidgetTester tester, int totalMs) async {
  for (var t = 0; t < totalMs; t += 16) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// Прозрачность эмблемы: произведение всех `Opacity` над ней.
double _emblemAlpha(WidgetTester tester) {
  var v = 1.0;
  for (final e
      in find
          .ancestor(
            of: find.byKey(introBadgeKey),
            matching: find.byType(Opacity),
          )
          .evaluate()) {
    v *= (e.widget as Opacity).opacity;
  }
  return v;
}

/// Обе строки приветствия дорисованы: ни одной анимирующейся (рисунок исчез, остался обычный `Text`).
bool _wordsSettled(WidgetTester tester) =>
    find
        .descendant(
          of: find.byType(GreetingLine),
          matching: find.byType(CustomPaint),
        )
        .evaluate()
        .isEmpty &&
    find.byType(GreetingLine).evaluate().length == 2;

Future<(IntroApp, Completer<UnlockResult>)> _hanging(
  WidgetTester tester,
) async {
  enableIntroMotion();
  final f = AuthFixture();
  f.names.value = 'Ибрагим';
  final answer = Completer<UnlockResult>();
  final app = await pumpIntroApp(tester, fixture: f);
  when(() => f.biometrics.authenticate(reason: any(named: 'reason')))
      .thenAnswer((_) => answer.future);
  await app.cubit.start();
  await until(tester, find.byKey(introWordsKey), maxMs: 4000);
  return (app, answer);
}

void main() {
  setUpAll(() async {
    await loadRoboto();
    registerFallbackValue('');
  });

  group('старт показа', () {
    testWidgets(
      'пока играет заставка, приветствие не стартует и не закрывает её; стартует, когда заставка закончилась',
      (tester) async {
        enableIntroMotion();
        final f = AuthFixture();
        final app = await pumpIntroApp(tester, fixture: f);
        await app.cubit.start();
        await tester.pump(const Duration(milliseconds: 100));
        expect(app.cubit.state, isA<AuthLocked>());
        expect(find.byType(SplashScreen), findsOneWidget);
        expect(
          introLayer,
          findsNothing,
          reason: 'заставку приветствие не накрывает',
        );
        await until(tester, find.byKey(introWordsKey), maxMs: 4000);
        expect(find.byType(SplashScreen), findsNothing);
        expect(
          _layer(tester).greetingElapsed,
          lessThan(const Duration(milliseconds: 200)),
        );
      },
    );
  });

  group('(а) Face ID «висит» бесконечно', () {
    testWidgets(
      'показ доходит до конца за ≈ 1,3–1,5 с; запрос Face ID через ≈ 500 мс, параллельно',
      (tester) async {
        final (app, _) = await _hanging(tester);
        final f = app.f;
        // до 450 мс показа запроса нет
        while (_layer(tester).greetingElapsed <
            const Duration(milliseconds: 440)) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        verifyNever(
          () => f.biometrics.authenticate(reason: any(named: 'reason')),
        );
        expect(
          _emblemAlpha(tester),
          greaterThan(0.3),
          reason: 'эмблема уже видна до запроса',
        );
        // после ≈ 500 мс запрос ушёл (ровно один), показ при этом идёт
        while (_layer(tester).greetingElapsed <
            const Duration(milliseconds: 650)) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
            .called(1);
        // Face ID так и не ответил: показ закончился к ≈ 1,45 с (последняя буква имени 550 + 6 × 40 + 650 = 1440 мс)
        while (_layer(tester).greetingElapsed <
            const Duration(milliseconds: 1500)) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(_emblemAlpha(tester), 1);
        expect(_wordsSettled(tester), isTrue, reason: 'слова дорисованы');
        expect(
          find.byKey(introKeyboardKey),
          findsNothing,
          reason: 'клавиатуры нет, пока Face ID не ответил',
        );
        expect(_layer(tester).stage, IntroStage.greeting);
      },
    );

    testWidgets(
      'Face ID висит 5 с: слова и эмблема всё это время на месте, показ не перезапускался',
      (tester) async {
        final (_, _) = await _hanging(tester);
        Duration last = Duration.zero;
        for (var i = 0; i < 300; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          final e = _layer(tester).greetingElapsed;
          expect(
            e,
            greaterThanOrEqualTo(last),
            reason: 'часы показа не идут назад',
          );
          last = e;
        }
        expect(last, greaterThan(const Duration(seconds: 4)));
        expect(_emblemAlpha(tester), 1);
        expect(_wordsSettled(tester), isTrue);
      },
    );
  });

  group('(б) Face ID успешен раньше конца показа', () {
    testWidgets(
      'эффект успеха и схлопывание ждут конца показа; слова и эмблема видны к успеху',
      (tester) async {
        enableIntroMotion();
        final f = AuthFixture();
        f.names.value = 'Ибрагим';
        final app = await pumpIntroApp(tester, fixture: f);
        // ответ сразу: успех на ≈ 500 мс показа, то есть задолго до конца показа (1440 мс)
        await app.cubit.start();
        await until(tester, find.byKey(introWordsKey), maxMs: 4000);
        var successAt = Duration.zero;
        var sawEarlySuccess = false;
        var guard = 0;
        while (_layer(tester).stage == IntroStage.greeting && guard++ < 600) {
          await tester.pump(const Duration(milliseconds: 16));
          // успех Face ID уже прошёл, а эффект ещё не начат: слова и эмблема идут к концу показа
          final authed =
              app.cubit.state is AuthAuthenticated ||
              app.cubit.state is AuthConnecting;
          if (authed &&
              _layer(tester).greetingElapsed <
                  const Duration(milliseconds: 1400)) {
            expect(
              _layer(tester).stage,
              IntroStage.greeting,
              reason: 'эффект успеха не стартует раньше конца показа',
            );
            sawEarlySuccess = true;
          }
        }
        expect(
          sawEarlySuccess,
          isTrue,
          reason: 'Face ID успел раньше конца показа',
        );
        successAt = _layer(tester).greetingElapsed;
        expect(_layer(tester).stage, IntroStage.success);
        expect(
          successAt,
          greaterThanOrEqualTo(const Duration(milliseconds: 1440)),
          reason: 'успех начинается не раньше конца показа',
        );
        expect(_emblemAlpha(tester), 1);
        expect(_wordsSettled(tester), isTrue);
        // схлопывание не раньше конца показа плюс вспышка и пауза (700 + 750 мс)
        while (_layer(tester).stage == IntroStage.success && guard++ < 2000) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(
          _layer(tester).greetingElapsed,
          greaterThanOrEqualTo(const Duration(milliseconds: 1440 + 1450 - 40)),
        );
      },
    );
  });

  group('(в) провал Face ID', () {
    testWidgets(
      'клавиатура поднимается поверх показанных слов, слова не играют заново',
      (tester) async {
        final (app, answer) = await _hanging(tester);
        await _step(tester, 1700);
        expect(_wordsSettled(tester), isTrue);
        final before = _layer(tester).greetingElapsed;
        answer.complete(UnlockResult.cancelled);
        var last = before;
        for (var i = 0; i < 120; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          final e = _layer(tester).greetingElapsed;
          expect(e, greaterThanOrEqualTo(last), reason: 'показ не перезапущен');
          expect(_emblemAlpha(tester), 1, reason: 'эмблема не мигает');
          expect(
            _wordsSettled(tester),
            isTrue,
            reason: 'слова не проигрываются заново',
          );
          last = e;
        }
        expect(find.byKey(introKeyboardKey), findsOneWidget);
        expect(find.byKey(introWordsKey), findsOneWidget);
        expect(app.cubit.state, isA<AuthLocked>());
      },
    );

    testWidgets(
      'провал в середине показа: слова доигрывают, а клавиатура выезжает поверх них',
      (tester) async {
        final (app, answer) = await _hanging(tester);
        while (_layer(tester).greetingElapsed <
            const Duration(milliseconds: 700)) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final at = _layer(tester).greetingElapsed;
        answer.complete(UnlockResult.cancelled);
        await _step(tester, 160);
        expect(find.byKey(introKeyboardKey), findsOneWidget);
        expect(_layer(tester).greetingElapsed, greaterThan(at));
        expect(_layer(tester).stage, IntroStage.greeting);
        // слова ещё играют (показ идёт до 1440 мс), и их никто не сбросил
        expect(_wordsSettled(tester), isFalse);
        await _step(tester, 1000);
        expect(_wordsSettled(tester), isTrue);
        expect(app.cubit.state, isA<AuthLocked>());
      },
    );
  });

  group('(г) тёплый возврат', () {
    testWidgets(
      'после ухода в фон на 6 минут слова и эмблема показываются с нуля, как на холодном старте',
      (tester) async {
        enableIntroMotion();
        final f = AuthFixture(faceId: false);
        f.names.value = 'Ибрагим';
        final app = await pumpIntroApp(tester, fixture: f);
        await app.cubit.start();
        await until(tester, find.byKey(introKeyboardKey), maxMs: 4000);
        await _step(tester, 1600);
        await tapPin(tester, testPin);
        await untilGone(tester, introLayer, maxMs: 12000);
        // в фон, возврат через 6 минут
        for (final s in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        app.f.now = app.f.now.add(const Duration(minutes: 6));
        for (final s in [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        await tester.pump();
        await _step(tester, 400);
        expect(app.cubit.state, isA<AuthLocked>());
        final elapsed = _layer(tester).greetingElapsed;
        expect(
          elapsed.inMilliseconds,
          inInclusiveRange(300, 520),
          reason: 'показ начался с нуля при возврате, а не «в прошлом»',
        );
        expect(
          _emblemAlpha(tester),
          greaterThan(0.2),
          reason: 'эмблема уже появляется',
        );
        await _step(tester, 1400);
        expect(_emblemAlpha(tester), 1);
        expect(_wordsSettled(tester), isTrue);
      },
    );

    testWidgets(
      'тёплый возврат с Face ID: запрос через ≈ 500 мс показа и только когда приложение активно',
      (tester) async {
        enableIntroMotion();
        final f = AuthFixture();
        final app = await pumpIntroApp(tester, fixture: f);
        await app.cubit.start();
        await until(tester, find.byKey(introWordsKey), maxMs: 6000);
        await untilGone(tester, introLayer, maxMs: 12000);
        clearInteractions(f.biometrics);
        for (final s in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        app.f.now = app.f.now.add(const Duration(minutes: 6));
        final answer = Completer<UnlockResult>();
        when(() => f.biometrics.authenticate(reason: any(named: 'reason')))
            .thenAnswer((_) => answer.future);
        for (final s in [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        await tester.pump();
        await _step(tester, 800);
        verifyNever(
          () => f.biometrics.authenticate(reason: any(named: 'reason')),
        );
        expect(
          _emblemAlpha(tester),
          greaterThan(0.5),
          reason: 'показ идёт и без Face ID и активной сцены',
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await _step(tester, 100);
        verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
            .called(1);
      },
    );
  });

  group('«Уменьшить движение»', () {
    testWidgets(
      'запрос Face ID тоже не раньше 500 мс показа; показ без букв за 200 мс',
      (tester) async {
        enableIntroMotion();
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final f = AuthFixture();
        final answer = Completer<UnlockResult>();
        final app = await pumpIntroApp(tester, fixture: f);
        when(() => f.biometrics.authenticate(reason: any(named: 'reason')))
            .thenAnswer((_) => answer.future);
        await app.cubit.start();
        await until(tester, find.byKey(introWordsKey), maxMs: 4000);
        while (_layer(tester).greetingElapsed <
            const Duration(milliseconds: 400)) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        verifyNever(
          () => f.biometrics.authenticate(reason: any(named: 'reason')),
        );
        while (_layer(tester).greetingElapsed <
            const Duration(milliseconds: 650)) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
            .called(1);
        expect(_emblemAlpha(tester), 1);
      },
    );
  });
}
