import 'dart:async';

import 'package:app/core/format/money.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/auth/ui/intro/intro_layer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../support/intro_harness.dart';
import '../support/roboto.dart';

// Правило снятия нативной крышки (этап 8Г). Нативная сторона держит крышку, поставленную при уходе сцены в неактивное состояние, и снимает
// её, только когда сцена активна и Dart подтвердил кадр текущего экрана вызовом `screenShown`. Здесь проверяется сторона Dart на подменённом
// канале (`IntroApp.events`: `sensitive:true|false` и `shown` по порядку): подтверждение не уходит, пока приложение не `resumed` (на
// телефоне это совпадает с `scene-activate`), и раньше чем через два кадра после последней смены экрана или возврата. Последовательность
// журнала телефона: `hidden`, `inactive`, смена на `AuthLocked`, `setSensitive(false)`, только потом `scene-activate`.

final String _amount = formatKopecks(150012345);

const _toBackground = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];

void _lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
  for (final s in states) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
}

Future<IntroApp> _overview(WidgetTester tester) async {
  final app = await pumpIntroApp(tester);
  await app.cubit.start();
  await until(tester, find.text(_amount), maxMs: 8000);
  await untilGone(tester, introLayer);
  app.events.clear();
  return app;
}

/// Кадры без смены состояния (дают `endOfFrame` дойти).
Future<void> _frames(WidgetTester tester, int n) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  setUpAll(() async {
    await loadRoboto();
    registerFallbackValue('');
  });

  void faceIdPending(IntroApp app) =>
      when(() => app.f.biometrics.authenticate(reason: any(named: 'reason')))
          .thenAnswer((_) => Completer<UnlockResult>().future);

  group('возврат после relockAfter (журнал телефона)', () {
    testWidgets(
      'hidden, inactive, смена на AuthLocked, setSensitive(false): подтверждения нет, пока приложение не resumed',
      (tester) async {
        final app = await _overview(tester);
        _lifecycle(tester, _toBackground);
        app.f.now = app.f.now.add(const Duration(minutes: 6));
        faceIdPending(app);
        _lifecycle(tester, [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
        ]);
        expect(app.cubit.state, isA<AuthLocked>());
        await _frames(tester, 12);
        expect(
          app.events,
          ['sensitive:false'],
          reason: 'кадр блокировки давно показан и publish ушёл, но сцена ещё не активна',
        );
        expect(app.confirms, 0);

        // scene-activate: Dart получает resumed
        _lifecycle(tester, [AppLifecycleState.resumed]);
        expect(
          app.confirms,
          0,
          reason: 'сразу после активации рано: нужны два кадра',
        );
        await tester.pump();
        expect(app.confirms, 0, reason: 'один кадр после активации мало');
        await tester.pump();
        await tester.pump();
        expect(app.confirms, 1);
        expect(app.events, ['sensitive:false', 'shown']);
      },
    );

    testWidgets(
      'подтверждение кадра созрело раньше активации: уходит только после resumed и двух кадров',
      (tester) async {
        final app = await _overview(tester);
        _lifecycle(tester, _toBackground);
        app.f.now = app.f.now.add(const Duration(minutes: 6));
        faceIdPending(app);
        _lifecycle(tester, [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
        ]);
        await _frames(tester, 30);
        expect(app.confirms, 0);
        _lifecycle(tester, [AppLifecycleState.resumed]);
        await _frames(tester, 1);
        expect(app.confirms, 0);
        await _frames(tester, 2);
        expect(app.confirms, 1);
      },
    );

    testWidgets(
      'активация раньше подтверждения: resumed сразу за inactive, подтверждение через два кадра',
      (tester) async {
        final app = await _overview(tester);
        _lifecycle(tester, _toBackground);
        app.f.now = app.f.now.add(const Duration(minutes: 6));
        faceIdPending(app);
        _lifecycle(tester, [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]);
        expect(app.confirms, 0);
        await tester.pump();
        expect(app.confirms, 0);
        await tester.pump();
        await tester.pump();
        expect(app.confirms, 1);
        expect(app.events.last, 'shown');
      },
    );

    testWidgets('смена состояния после resumed начинает отсчёт заново', (
      tester,
    ) async {
      final app = await _overview(tester);
      _lifecycle(tester, _toBackground);
      app.f.now = app.f.now.add(const Duration(minutes: 6));
      final answer = Completer<UnlockResult>();
      when(() => app.f.biometrics.authenticate(reason: any(named: 'reason')))
          .thenAnswer((_) => answer.future);
      _lifecycle(tester, [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      await _frames(tester, 2);
      expect(
        app.confirms,
        0,
        reason: 'два кадра ещё не прошли после последнего события',
      );
      await _frames(tester, 3);
      expect(app.confirms, 1);
      // Face ID отменён: новое состояние AuthLocked (busy → не busy), подтверждение заново
      answer.complete(UnlockResult.cancelled);
      await tester.pump();
      await tester.pump();
      expect(
        app.confirms,
        1,
        reason: 'отсчёт заново: прошло меньше двух кадров',
      );
      await _frames(tester, 4);
      expect(app.confirms, 2);
    });

    testWidgets('уход в фон до подтверждения отменяет ожидание', (
      tester,
    ) async {
      final app = await _overview(tester);
      _lifecycle(tester, _toBackground);
      app.f.now = app.f.now.add(const Duration(minutes: 6));
      faceIdPending(app);
      _lifecycle(tester, [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      await tester.pump();
      // пользователь снова смахнул приложение: подтверждение к новому уходу не относится
      _lifecycle(tester, [AppLifecycleState.inactive]);
      await _frames(tester, 8);
      expect(app.confirms, 0);
      _lifecycle(tester, [AppLifecycleState.hidden, AppLifecycleState.paused]);
      await _frames(tester, 8);
      expect(app.confirms, 0);
    });
  });

  group('возврат без блокировки (меньше 5 минут)', () {
    testWidgets('подтверждение только после resumed и двух кадров', (
      tester,
    ) async {
      final app = await _overview(tester);
      _lifecycle(tester, _toBackground);
      app.f.now = app.f.now.add(const Duration(minutes: 2));
      _lifecycle(tester, [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
      ]);
      expect(app.cubit.state, isA<AuthAuthenticated>());
      await _frames(tester, 12);
      expect(app.confirms, 0, reason: 'сцена ещё не активна');
      _lifecycle(tester, [AppLifecycleState.resumed]);
      await tester.pump();
      expect(app.confirms, 0);
      await tester.pump();
      await tester.pump();
      expect(app.confirms, 1);
      expect(find.text(_amount), findsOneWidget);
    });

    testWidgets(
      'Face ID-диалог (inactive и обратно) не даёт подтверждения до resumed',
      (tester) async {
        final app = await _overview(tester);
        _lifecycle(tester, [AppLifecycleState.inactive]);
        await _frames(tester, 10);
        expect(app.confirms, 0);
        _lifecycle(tester, [AppLifecycleState.resumed]);
        await _frames(tester, 4);
        expect(app.confirms, 1);
      },
    );
  });

  group('возврат на приветствие и на схлопывание', () {
    testWidgets(
      'на приветствие: слой блокировки, подтверждение после resumed',
      (tester) async {
        enableIntroMotion();
        final app = await _overview(tester);
        _lifecycle(tester, _toBackground);
        app.f.now = app.f.now.add(const Duration(minutes: 6));
        faceIdPending(app);
        _lifecycle(tester, [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
        ]);
        await _frames(tester, 10);
        expect(find.text(_amount), findsNothing);
        expect(app.confirms, 0);
        _lifecycle(tester, [AppLifecycleState.resumed]);
        await _frames(tester, 4);
        expect(app.confirms, 1);
        expect(find.text(_amount), findsNothing);
        expect(
          tester.state<IntroLayerState>(find.byType(IntroLayer)).stage,
          IntroStage.greeting,
        );
      },
    );

    testWidgets(
      'на схлопывание (меньше 5 минут): подтверждение после resumed',
      (tester) async {
        enableIntroMotion();
        final app = await pumpIntroApp(tester);
        await app.cubit.start();
        var guard = 0;
        while (tester.state<IntroLayerState>(find.byType(IntroLayer)).stage !=
                IntroStage.collapse &&
            guard++ < 400) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await _frames(tester, 20);
        app.events.clear();
        _lifecycle(tester, _toBackground);
        app.f.now = app.f.now.add(const Duration(minutes: 1));
        _lifecycle(tester, [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
        ]);
        await _frames(tester, 10);
        expect(app.confirms, 0);
        _lifecycle(tester, [AppLifecycleState.resumed]);
        await _frames(tester, 4);
        expect(app.confirms, 1);
      },
    );
  });

  group('смены экрана при активном приложении', () {
    testWidgets(
      'подтверждение кадра уходит и без ухода в фон (нативная сторона его игнорирует)',
      (tester) async {
        final app = await pumpIntroApp(tester);
        await app.cubit.start();
        await _frames(tester, 8);
        expect(app.confirms, greaterThan(0));
      },
    );
  });
}
