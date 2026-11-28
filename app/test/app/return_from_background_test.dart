import 'dart:async';

import 'package:app/core/format/money.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/intro_harness.dart';
import '../support/roboto.dart';

// Возврат из фона (7И, в силе и на этапе 8Б): решение о блокировке принимается на самом раннем событии возврата (`hidden` → `inactive`),
// `AuthLocked` ставится до первого кадра, и ни в одном кадре возврата нет «Обзора» с данными; слой приветствия непрозрачен с первого
// же кадра (в том числе при включённом движении). Face ID запрашивает слой, когда сцена снова активна. Имена выдуманные.

final String _amount = formatKopecks(150012345);

typedef _Frame = ({bool overview, bool layer});
final List<_Frame> _log = [];
bool _recording = false;

const _toBackground = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];
const _returnUntilInactive = [
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
];

void _lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
  for (final s in states) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
}

/// «Обзор» с данными на экране.
Future<IntroApp> _overview(WidgetTester tester, {AuthFixture? fixture}) async {
  final app = await pumpIntroApp(tester, fixture: fixture);
  await app.cubit.start();
  await until(tester, find.text(_amount), maxMs: 8000);
  await untilGone(tester, introLayer);
  expect(find.text(_amount), findsOneWidget);
  app.events.clear();
  return app;
}

void main() {
  setUpAll(() async {
    await loadRoboto();
    registerFallbackValue('');
    TestWidgetsFlutterBinding.ensureInitialized().addPersistentFrameCallback((
      _,
    ) {
      if (!_recording) return;
      _log.add((
        overview: find.text(_amount).evaluate().isNotEmpty,
        layer: introLayer.evaluate().isNotEmpty,
      ));
    });
  });

  setUp(() {
    _log.clear();
    _recording = false;
  });
  tearDown(() => _recording = false);

  group('возврат после relockAfter', () {
    testWidgets('решение на hidden → inactive: Locked до первого кадра', (
      tester,
    ) async {
      final app = await _overview(tester);
      _lifecycle(tester, _toBackground);
      app.f.now = app.f.now.add(const Duration(minutes: 6));
      _lifecycle(tester, _returnUntilInactive);
      expect(app.cubit.state, isA<AuthLocked>());
      expect(app.cubit.token, isNull);
    });

    testWidgets('решение принято один раз: позже на resumed не меняется', (
      tester,
    ) async {
      final app = await _overview(tester);
      _lifecycle(tester, _toBackground);
      app.f.now = app.f.now.add(const Duration(minutes: 4, seconds: 59));
      _lifecycle(tester, _returnUntilInactive);
      expect(app.cubit.state, isA<AuthAuthenticated>());
      app.f.now = app.f.now.add(const Duration(minutes: 2));
      _lifecycle(tester, [AppLifecycleState.resumed]);
      await ms(tester, 16);
      expect(app.cubit.state, isA<AuthAuthenticated>());
    });

    for (final motion in [false, true]) {
      testWidgets(
        'ни в одном кадре возврата нет «Обзора», слой с первого кадра (движение: $motion)',
        (tester) async {
          if (motion) enableIntroMotion();
          final app = await _overview(tester);
          if (motion) {
            // с движением «Обзор» уходит с экрана не сразу: слой схлопывается; ждём, пока он ушёл
            await untilGone(tester, introLayer);
          }
          _lifecycle(tester, _toBackground);
          app.f.now = app.f.now.add(const Duration(minutes: 6));
          final answer = Completer<UnlockResult>();
          when(
            () => app.f.biometrics.authenticate(reason: any(named: 'reason')),
          ).thenAnswer((_) => answer.future);
          _recording = true;
          _lifecycle(tester, _returnUntilInactive);
          for (var i = 0; i < 6; i++) {
            await ms(tester, 16);
          }
          _lifecycle(tester, [AppLifecycleState.resumed]);
          for (var i = 0; i < 12; i++) {
            await ms(tester, 16);
          }
          expect(_log, isNotEmpty);
          expect(
            _log.where((f) => f.overview),
            isEmpty,
            reason: 'ни одного кадра с данными «Обзора»',
          );
          expect(
            _log.first.layer,
            isTrue,
            reason: 'первый же кадр: слой приветствия',
          );
          expect(
            _log.every((f) => f.layer),
            isTrue,
            reason: 'слой непрозрачен все кадры, без затухания',
          );
          answer.complete(UnlockResult.cancelled);
          await ms(tester, 16);
        },
      );
    }

    testWidgets('Face ID запрашивается на resumed, а не на inactive', (
      tester,
    ) async {
      final app = await _overview(tester);
      _lifecycle(tester, _toBackground);
      app.f.now = app.f.now.add(const Duration(minutes: 6));
      clearInteractions(app.f.biometrics);
      _lifecycle(tester, _returnUntilInactive);
      await ms(tester, 16);
      await ms(tester, 16);
      verifyNever(
        () => app.f.biometrics.authenticate(reason: any(named: 'reason')),
      );
      _lifecycle(tester, [AppLifecycleState.resumed]);
      await ms(tester, 16);
      await ms(tester, 16);
      verify(() => app.f.biometrics.authenticate(reason: any(named: 'reason')))
          .called(1);
    });

    testWidgets(
      'публикация «чувствительного экрана нет» идёт после двух кадров, подтверждение кадра (screenShown) после resumed и ещё двух кадров',
      (tester) async {
        final app = await _overview(tester);
        _lifecycle(tester, _toBackground);
        app.f.now = app.f.now.add(const Duration(minutes: 6));
        when(() => app.f.biometrics.authenticate(reason: any(named: 'reason')))
            .thenAnswer((_) => Completer<UnlockResult>().future);
        _lifecycle(tester, [
          ..._returnUntilInactive,
          AppLifecycleState.resumed,
        ]);
        await tester.pump();
        expect(app.events, isEmpty, reason: 'после первого кадра рано');
        await tester.pump();
        expect(app.events, ['sensitive:false']);
        for (var i = 0; i < 10; i++) {
          await ms(tester, 16);
        }
        expect(
          app.confirms,
          1,
          reason: 'подтверждение кадра одно, после resumed',
        );
        expect(
          app.events.indexOf('sensitive:false'),
          lessThan(app.events.indexOf('shown')),
          reason: 'кадр блокировки подтверждён после публикации',
        );
      },
    );

    testWidgets('время ухода записывается на hidden: hidden, затем paused', (
      tester,
    ) async {
      final app = await _overview(tester);
      _lifecycle(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]);
      app.f.now = app.f.now.add(const Duration(minutes: 4));
      _lifecycle(tester, [AppLifecycleState.paused]);
      app.f.now = app.f.now.add(const Duration(minutes: 2));
      _lifecycle(tester, _returnUntilInactive);
      expect(
        app.cubit.state,
        isA<AuthLocked>(),
        reason: '6 минут от hidden, а не 2 от paused',
      );
    });

    testWidgets('без hidden (сразу paused): время всё равно записано', (
      tester,
    ) async {
      final app = await _overview(tester);
      _lifecycle(tester, [
        AppLifecycleState.inactive,
        AppLifecycleState.paused,
      ]);
      app.f.now = app.f.now.add(const Duration(minutes: 6));
      _lifecycle(tester, _returnUntilInactive);
      expect(app.cubit.state, isA<AuthLocked>());
    });
  });

  group('возврат до relockAfter', () {
    testWidgets(
      '«Обзор» остаётся, подтверждение кадра через два кадра после resumed',
      (tester) async {
        final app = await _overview(tester);
        _lifecycle(tester, _toBackground);
        app.f.now = app.f.now.add(const Duration(minutes: 1));
        _recording = true;
        _lifecycle(tester, _returnUntilInactive);
        expect(app.cubit.state, isA<AuthAuthenticated>());
        await tester.pump();
        _lifecycle(tester, [AppLifecycleState.resumed]);
        expect(app.confirms, 0);
        await tester.pump();
        expect(app.confirms, 0);
        await tester.pump();
        expect(app.confirms, 1);
        for (var i = 0; i < 6; i++) {
          await ms(tester, 16);
        }
        expect(app.confirms, 1);
        expect(_log.every((f) => f.overview && !f.layer), isTrue);
      },
    );

    testWidgets('ровно relockAfter не блокирует', (tester) async {
      final app = await _overview(tester);
      _lifecycle(tester, _toBackground);
      app.f.now = app.f.now.add(const Duration(minutes: 5));
      _lifecycle(tester, _returnUntilInactive);
      expect(app.cubit.state, isA<AuthAuthenticated>());
    });
  });

  group('Face ID и другие inactive без ухода в фон', () {
    testWidgets('диалог Face ID на «Обзоре»: блокировки и публикаций нет', (
      tester,
    ) async {
      final app = await _overview(tester);
      app.f.now = app.f.now.add(const Duration(minutes: 10));
      _recording = true;
      _lifecycle(tester, [AppLifecycleState.inactive]);
      await tester.pump();
      _lifecycle(tester, [AppLifecycleState.resumed]);
      for (var i = 0; i < 3; i++) {
        await ms(tester, 16);
      }
      expect(app.cubit.state, isA<AuthAuthenticated>());
      expect(_log.every((f) => f.overview && !f.layer), isTrue);
      expect(app.published, isEmpty);
    });

    testWidgets(
      'Face ID идёт на экране разблокировки: заставки и повторной блокировки нет',
      (tester) async {
        final f = AuthFixture();
        final answer = Completer<UnlockResult>();
        when(() => f.biometrics.authenticate(reason: any(named: 'reason')))
            .thenAnswer((_) => answer.future);
        final app = await pumpIntroApp(tester, fixture: f);
        unawaited(app.cubit.start());
        await ms(tester, 16);
        await ms(tester, 16);
        expect(introLayer, findsOneWidget);
        app.events.clear();
        _lifecycle(tester, [AppLifecycleState.inactive]);
        await ms(tester, 16);
        _lifecycle(tester, [AppLifecycleState.resumed]);
        await ms(tester, 16);
        expect(app.events, isEmpty);
        expect(app.cubit.state, isA<AuthLocked>());
        answer.complete(UnlockResult.cancelled);
        await ms(tester, 16);
      },
    );
  });

  group('возврат на экранах без данных', () {
    testWidgets(
      'экран кода активации: возврат после 10 минут ничего не блокирует',
      (tester) async {
        final f = AuthFixture(stored: null, withPin: false);
        final app = await pumpIntroApp(tester, fixture: f);
        await app.cubit.start();
        await ms(tester, 16);
        _lifecycle(tester, _toBackground);
        f.now = f.now.add(const Duration(minutes: 10));
        _lifecycle(tester, _returnUntilInactive);
        expect(app.cubit.state, isA<AuthNeedsCode>());
        _lifecycle(tester, [AppLifecycleState.resumed]);
        await ms(tester, 16);
        await ms(tester, 16);
        expect(find.text('Введите код активации'), findsOneWidget);
      },
    );
  });
}
