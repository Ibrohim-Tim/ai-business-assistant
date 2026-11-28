import 'package:app/app/privacy_cover_channel.dart';
import 'package:app/core/format/money.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/intro_harness.dart';
import '../support/roboto.dart';

// Заставка-крышка в переключателе приложений: когда нативной стороне сообщается «чувствительный экран» (этап 8Б: вместо блюра
// непрозрачная брендовая заставка; условия те же, что в 7Ж, 7З, 7И). Карта состояний записана отдельно от кода: экран кода активации,
// «Обзор» (когда слой приветствия его уже не закрывает) и «Оплата истекла» показывают или принимают данные; запуск, экраны своего кода
// (создание, повтор, Face ID, ввод и пауза), «подключение» и «нет связи» нет. Имена выдуманные.

void main() {
  setUpAll(loadRoboto);

  group('карта состояний', () {
    final sensitive = <String, AuthState>{
      'экран кода активации': const AuthNeedsCode(),
      'экран кода активации с пояснением': const AuthNeedsCode(
        notice: AuthNotice.sessionExpired,
      ),
      '«Обзор»': const AuthAuthenticated(testProfile),
      '«Оплата истекла»': const AuthSubscriptionInactive(testProfile),
      '«Оплата истекла», проверка': const AuthSubscriptionInactive(
        testProfile,
        checking: true,
      ),
    };
    final plain = <String, AuthState>{
      'запуск': const AuthStarting(),
      'ввод кода': const AuthLocked(),
      'ввод кода, идёт Face ID': const AuthLocked(busy: true, faceId: true),
      'ввод кода, пауза': AuthLocked(
        failures: 5,
        pausedUntil: DateTime.utc(2026, 11, 3, 12),
      ),
      'создание кода': const AuthCreatingPin(),
      'создание кода, коды не совпали': const AuthCreatingPin(
        notice: PinNotice.mismatch,
      ),
      'повтор кода': const AuthConfirmingPin(),
      'предложение Face ID': const AuthOfferingFaceId(),
      'предложение Face ID, идёт запрос': const AuthOfferingFaceId(busy: true),
      'предложение Face ID, не прошёл': const AuthOfferingFaceId(failed: true),
      '«подключение»': const AuthConnecting(),
      'нет связи': const AuthUnavailable(UnavailableReason.network),
      'сервер недоступен': const AuthUnavailable(UnavailableReason.server),
      'хранилище': const AuthUnavailable(UnavailableReason.storage),
    };
    sensitive.forEach((name, state) {
      test(
        '$name: заставка нужна',
        () => expect(isSensitiveState(state), isTrue),
      );
    });
    plain.forEach((name, state) {
      test(
        '$name: заставка не нужна',
        () => expect(isSensitiveState(state), isFalse),
      );
    });
    test('слой приветствия закрывает «Обзор»: заставка не нужна, пока данные не видны', () {
      expect(
        isSensitiveState(
          const AuthAuthenticated(testProfile),
          welcomeCovers: true,
        ),
        isFalse,
      );
      expect(
        isSensitiveState(const AuthNeedsCode(), welcomeCovers: true),
        isTrue,
      );
      expect(
        isSensitiveState(
          const AuthSubscriptionInactive(testProfile),
          welcomeCovers: true,
        ),
        isTrue,
        reason: 'слой «Оплату истекла» не закрывает',
      );
    });
  });

  group('публикации нативной стороне', () {
    final amount = formatKopecks(150012345);

    testWidgets(
      'холодный старт с Face ID: пока слой закрывает «Обзор», ничего; данные открылись — true',
      (tester) async {
        final app = await pumpIntroApp(tester);
        await app.cubit.start();
        for (var i = 0; i < 6; i++) {
          await ms(tester, 16);
        }
        expect(find.text(amount), findsOneWidget);
        expect(
          app.published,
          [true],
          reason: 'экран кода и приветствие данных не показывают, «Обзор» с данными — да',
        );
      },
    );

    testWidgets('код активации: true', (tester) async {
      final f = AuthFixture(stored: null, withPin: false);
      final app = await pumpIntroApp(tester, fixture: f);
      await app.cubit.start();
      for (var i = 0; i < 3; i++) {
        await ms(tester, 16);
      }
      expect(app.published, [true]);
    });

    testWidgets(
      'цепочка «Обзор» → фон больше 5 минут → экран кода: false после двух кадров',
      (tester) async {
        final app = await pumpIntroApp(tester);
        await app.cubit.start();
        for (var i = 0; i < 6; i++) {
          await ms(tester, 16);
        }
        app.events.clear();
        for (final s in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        app.f.now = app.f.now.add(const Duration(minutes: 6));
        when(() => app.f.biometrics.authenticate(reason: any(named: 'reason')))
            .thenAnswer((_) async => UnlockResult.cancelled);
        for (final s in [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        await tester.pump();
        expect(app.published, isEmpty, reason: 'после первого кадра рано');
        await tester.pump();
        expect(app.published, [false]);
        expect(find.text(amount), findsNothing);
        expect(introLayer, findsOneWidget);
      },
    );

    testWidgets(
      'возврат до 5 минут: «Обзор» остаётся, подтверждение кадра через два кадра после resumed',
      (tester) async {
        final app = await pumpIntroApp(tester);
        await app.cubit.start();
        for (var i = 0; i < 6; i++) {
          await ms(tester, 16);
        }
        app.events.clear();
        for (final s in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        app.f.now = app.f.now.add(const Duration(minutes: 1));
        for (final s in [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        await tester.pump();
        expect(app.confirms, 0);
        await tester.pump();
        await tester.pump();
        expect(app.confirms, 1);
        expect(find.text(amount), findsOneWidget);
        expect(introLayer, findsNothing);
      },
    );
  });
}
