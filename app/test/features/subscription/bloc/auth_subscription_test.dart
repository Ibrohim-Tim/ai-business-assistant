import 'dart:async';

import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/subscription/data/subscription_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';

// Сессия и подписка: что показывает приложение после `/me`, как реагирует на ответы сервера (403 и 503 на запросах
// данных), «Проверить оплату», возврат из фона на экране оплаты.

Future<AuthCubit> started(AuthFixture f) async {
  final c = f.cubit();
  addTearDown(c.close);
  await c.startUnlocked();
  return c;
}

/// Записывает все состояния, выпущенные с этого момента.
List<AuthState> record(AuthCubit c) {
  final seen = <AuthState>[];
  final sub = c.stream.listen(seen.add);
  addTearDown(sub.cancel);
  return seen;
}

void main() {
  setUpAll(() => registerFallbackValue(''));

  late AuthFixture f;
  setUp(() => f = AuthFixture());

  group('после загрузки /me', () {
    for (final status in [
      SubscriptionStatus.expired,
      SubscriptionStatus.none,
    ]) {
      test(
        '${status.name}: экран оплаты с профилем, не основное приложение',
        () async {
          final profile = profileWith(status);
          f.meReturns(profile);
          final c = await started(f);
          expect(c.state, AuthSubscriptionInactive(profile));
          expect(c.token, storedToken);
        },
      );
    }

    for (final profile in [
      profileWith(SubscriptionStatus.active),
      profileWith(SubscriptionStatus.unknown),
      testProfile,
    ]) {
      test(
        '${profile.subscription?.status.name ?? 'поля нет'}: основное приложение',
        () async {
          f.meReturns(profile);
          final c = await started(f);
          expect(c.state, AuthAuthenticated(profile));
        },
      );
    }

    test(
      'активация нового кода с истёкшей подпиской тоже ведёт на экран оплаты',
      () async {
        f = AuthFixture(stored: null);
        final profile = profileWith(SubscriptionStatus.expired);
        f.meReturns(profile);
        final c = await started(f);
        final outcome = await activateFully(
          c,
          code: 'ABCD-EFGH-JKLM',
          deviceLabel: 'x',
        );
        expect(outcome, ActivationOutcome.success);
        expect(c.state, AuthSubscriptionInactive(profile));
      },
    );

    test('после блокировки и разблокировки статус читается заново', () async {
      f.meReturns(profileWith(SubscriptionStatus.active));
      final c = await started(f);
      f.meReturns(profileWith(SubscriptionStatus.expired));
      c.onAppPaused();
      f.now = f.now.add(const Duration(minutes: 6));
      await c.onAppResumed();
      await c.unlockWithFaceId();
      expect(
        c.state,
        AuthSubscriptionInactive(profileWith(SubscriptionStatus.expired)),
      );
    });
  });

  group('403 subscription_inactive на запросе данных (хук)', () {
    test('из основного режима: экран оплаты, статус expired, реквизиты и дата те же, /me заново не просится', () async {
      final active = profileWith(SubscriptionStatus.active);
      f.meReturns(active);
      final c = await started(f);
      final seen = record(c);
      c.subscriptionInactive();
      await Future<void>.delayed(Duration.zero);
      expect(seen, [
        AuthSubscriptionInactive(
          active.withSubscriptionStatus(SubscriptionStatus.expired),
        ),
      ]);
      final shown = (c.state as AuthSubscriptionInactive).profile;
      expect(shown.payment, testPayment);
      expect(shown.subscription!.paidUntil, active.subscription!.paidUntil);
      verify(() => f.api.me()).called(1); // только при входе
      expect(c.token, storedToken); // сессия цела
    });

    test('профиль без поля подписки тоже становится «истекла»', () async {
      final c = await started(f);
      c.subscriptionInactive();
      expect(
        (c.state as AuthSubscriptionInactive).profile.subscription,
        const SubscriptionInfo(status: SubscriptionStatus.expired),
      );
    });

    test('повтор от параллельных запросов ничего не выпускает', () async {
      final c = await started(f);
      final seen = record(c);
      c.subscriptionInactive();
      c.subscriptionInactive();
      c.subscriptionInactive();
      await Future<void>.delayed(Duration.zero);
      expect(seen, hasLength(1));
    });

    test(
      'токена нет (после выхода): запоздавший ответ ничего не меняет',
      () async {
        final c = await started(f);
        await c.logout();
        final before = c.state;
        c.subscriptionInactive();
        expect(c.state, before);
        expect(c.state, isA<AuthNeedsCode>());
      },
    );

    test(
      'экран кода, блокировка, нет связи, подключение: хук ничего не меняет',
      () async {
        f = AuthFixture(stored: null);
        final code = await started(f);
        code.subscriptionInactive();
        expect(code.state, isA<AuthNeedsCode>());

        final f2 = AuthFixture();
        f2.meThrows(const ApiNetworkError());
        final unavailable = await started(f2);
        unavailable.subscriptionInactive();
        expect(
          unavailable.state,
          const AuthUnavailable(UnavailableReason.network),
        );

        final f3 = AuthFixture();
        f3.faceIdReturns([UnlockResult.cancelled]);
        final locked = await started(f3);
        locked.subscriptionInactive();
        expect(locked.state, isA<AuthLocked>());
      },
    );
  });

  group('503 subscription_unavailable на запросе данных (хук)', () {
    test(
      'из основного режима: «нет связи» с повтором, не экран оплаты',
      () async {
        final c = await started(f);
        c.subscriptionUnavailable();
        expect(c.state, const AuthUnavailable(UnavailableReason.server));
        expect(c.token, storedToken);
      },
    );

    test('«Повторить» заново читает /me и возвращает в приложение или на экран оплаты', () async {
      final c = await started(f);
      c.subscriptionUnavailable();
      f.meReturns(profileWith(SubscriptionStatus.active));
      await c.retry();
      expect(
        c.state,
        AuthAuthenticated(profileWith(SubscriptionStatus.active)),
      );

      c.subscriptionUnavailable();
      f.meReturns(profileWith(SubscriptionStatus.expired));
      await c.retry();
      expect(c.state, isA<AuthSubscriptionInactive>());
    });

    test(
      'вне основного режима (экран оплаты, выход) хук ничего не меняет',
      () async {
        f.meReturns(profileWith(SubscriptionStatus.expired));
        final c = await started(f);
        final before = c.state;
        c.subscriptionUnavailable();
        expect(c.state, before);
        await c.logout();
        c.subscriptionUnavailable();
        expect(c.state, isA<AuthNeedsCode>());
      },
    );
  });

  group('«Проверить оплату»', () {
    late AuthCubit c;
    final expired = profileWith(SubscriptionStatus.expired);
    setUp(() async {
      f.meReturns(expired);
      c = await started(f);
      clearInteractions(f.api);
    });

    test('подписка действует: индикатор, затем основное приложение; /me запрошен один раз', () async {
      final active = profileWith(SubscriptionStatus.active);
      f.meReturns(active);
      final seen = record(c);
      await c.checkPayment();
      await Future<void>.delayed(Duration.zero);
      expect(seen, [
        AuthSubscriptionInactive(expired, checking: true),
        AuthAuthenticated(active),
      ]);
      verify(() => f.api.me()).called(1);
    });

    test(
      'незнакомый статус и отсутствие подписки возвращают в приложение',
      () async {
        f.meReturns(profileWith(SubscriptionStatus.unknown));
        await c.checkPayment();
        expect(c.state, isA<AuthAuthenticated>());
      },
    );

    test(
      'всё ещё не оплачено: остаёмся, пометка «пока не подтверждена»',
      () async {
        final seen = record(c);
        await c.checkPayment();
        await Future<void>.delayed(Duration.zero);
        expect(
          seen.last,
          AuthSubscriptionInactive(
            expired,
            notice: PaymentCheckNotice.notConfirmed,
          ),
        );
        expect((seen.last as AuthSubscriptionInactive).checking, isFalse);
      },
    );

    test('реквизиты в ответе обновляются', () async {
      const changed = PaymentInfo(
        sbpPhone: '+7 911 000-00-11',
        amountRub: 20000,
      );
      f.meReturns(profileWith(SubscriptionStatus.none, payment: changed));
      await c.checkPayment();
      expect((c.state as AuthSubscriptionInactive).profile.payment, changed);
    });

    test('нет связи и таймаут: остаёмся, причина «нет связи»', () async {
      for (final error in [const ApiNetworkError(), const ApiTimeout()]) {
        f.meThrows(error);
        await c.checkPayment();
        expect(
          c.state,
          AuthSubscriptionInactive(expired, notice: PaymentCheckNotice.network),
          reason: '$error',
        );
      }
    });

    test(
      'сервер недоступен и прочие ошибки: остаёмся, причина «сервер»',
      () async {
        for (final error in <ApiException>[
          const ApiServerError(500),
          const ApiRejected(400),
          const ApiBadResponse(),
        ]) {
          f.meThrows(error);
          await c.checkPayment();
          expect(
            c.state,
            AuthSubscriptionInactive(
              expired,
              notice: PaymentCheckNotice.server,
            ),
            reason: '$error',
          );
        }
      },
    );

    test('401: сессия закончена, токен стёрт', () async {
      f.meThrows(const ApiUnauthorized());
      await c.checkPayment();
      expect(c.state, const AuthNeedsCode(notice: AuthNotice.sessionExpired));
      expect(c.token, isNull);
      verify(() => f.tokens.delete()).called(1);
    });

    test('повторное нажатие во время проверки запроса не создаёт', () async {
      final gate = Completer<ClientProfile>();
      when(() => f.api.me()).thenAnswer((_) async => await gate.future);
      final first = c.checkPayment();
      final second = c.checkPayment();
      await Future<void>.delayed(Duration.zero);
      gate.complete(profileWith(SubscriptionStatus.active));
      await Future.wait([first, second]);
      verify(() => f.api.me()).called(1);
      expect(c.state, isA<AuthAuthenticated>());
    });

    test(
      'повторные проверки подряд все выполняются (признак проверки снимается)',
      () async {
        f.meThrows(const ApiNetworkError());
        await c.checkPayment();
        expect(
          (c.state as AuthSubscriptionInactive).notice,
          PaymentCheckNotice.network,
        );
        f.meThrows(const ApiServerError(500));
        await c.checkPayment();
        expect(
          (c.state as AuthSubscriptionInactive).notice,
          PaymentCheckNotice.server,
        );
        f.meReturns(expired);
        await c.checkPayment();
        expect(
          (c.state as AuthSubscriptionInactive).notice,
          PaymentCheckNotice.notConfirmed,
        );
        f.meReturns(profileWith(SubscriptionStatus.active));
        await c.checkPayment();
        expect(c.state, isA<AuthAuthenticated>());
        verify(() => f.api.me()).called(4);
      },
    );

    test('ответ на проверку, начатую под прежним токеном, после нового входа не применяется', () async {
      final gate = Completer<ClientProfile>();
      var calls = 0;
      when(() => f.api.me()).thenAnswer((_) {
        calls++;
        return calls == 1 ? gate.future : Future.value(expired);
      });
      final check = c.checkPayment();
      await Future<void>.delayed(Duration.zero);
      await c.logout();
      expect(
        await activateFully(c, code: 'ABCD-EFGH-JKLM', deviceLabel: 'x'),
        ActivationOutcome.success,
      );
      expect(c.token, newToken);
      expect(c.state, AuthSubscriptionInactive(expired));
      gate.complete(profileWith(SubscriptionStatus.active));
      await check;
      expect(
        c.state,
        AuthSubscriptionInactive(expired),
        reason: 'старый ответ не должен открыть приложение новой сессии',
      );
    });

    test('вне экрана оплаты проверка ничего не делает', () async {
      f.meReturns(profileWith(SubscriptionStatus.active));
      final ok = await started(f);
      clearInteractions(f.api);
      await ok.checkPayment();
      verifyNever(() => f.api.me());
      expect(ok.state, isA<AuthAuthenticated>());
    });

    test('после выхода во время проверки ответ не меняет состояние', () async {
      final gate = Completer<ClientProfile>();
      when(() => f.api.me()).thenAnswer((_) async => await gate.future);
      final check = c.checkPayment();
      await Future<void>.delayed(Duration.zero);
      await c.logout();
      gate.complete(profileWith(SubscriptionStatus.active));
      await check;
      expect(c.state, isA<AuthNeedsCode>());
    });

    test('тихая проверка (возврат из фона): индикатора нет; ошибка и «не подтверждена» молчат', () async {
      final seen = record(c);
      await c.checkPayment(silent: true);
      f.meThrows(const ApiNetworkError());
      await c.checkPayment(silent: true);
      f.meThrows(const ApiServerError(500));
      await c.checkPayment(silent: true);
      expect(
        seen.every(
          (s) =>
              s is AuthSubscriptionInactive && !s.checking && s.notice == null,
        ),
        isTrue,
      );
      expect(c.state, AuthSubscriptionInactive(expired));
    });

    test('тихая проверка с оплатой: приложение открывается', () async {
      f.meReturns(profileWith(SubscriptionStatus.active));
      await c.checkPayment(silent: true);
      expect(c.state, isA<AuthAuthenticated>());
    });
  });

  group('возврат из фона на экране оплаты', () {
    final expired = profileWith(SubscriptionStatus.expired);
    late AuthCubit c;
    setUp(() async {
      f.meReturns(expired);
      c = await started(f);
      clearInteractions(f.api);
    });

    test(
      'быстрее 5 минут: подписка проверяется заново, оплачена — приложение',
      () async {
        f.meReturns(profileWith(SubscriptionStatus.active));
        c.onAppPaused();
        f.now = f.now.add(const Duration(minutes: 1));
        await c.onAppResumed();
        await c.unlockWithFaceId();
        verify(() => f.api.me()).called(1);
        expect(c.state, isA<AuthAuthenticated>());
      },
    );

    test('не оплачена: остаёмся без пометок', () async {
      c.onAppPaused();
      await c.onAppResumed();
      await c.unlockWithFaceId();
      expect(c.state, AuthSubscriptionInactive(expired));
    });

    test('без события «в фон» возврат тоже проверяет', () async {
      f.meReturns(profileWith(SubscriptionStatus.active));
      await c.onAppResumed();
      await c.unlockWithFaceId();
      expect(c.state, isA<AuthAuthenticated>());
    });

    test('дольше 5 минут побеждает блокировка: Face ID, затем /me', () async {
      f.faceIdReturns([UnlockResult.cancelled]);
      c.onAppPaused();
      f.now = f.now.add(const Duration(minutes: 6));
      await c.onAppResumed();
      await c.unlockWithFaceId();
      expect(c.state, isA<AuthLocked>());
      expect(c.token, isNull);
      verifyNever(() => f.api.me());
    });

    test('после блокировки (дольше 5 минут) /me читается один раз, лишней проверки оплаты нет', () async {
      f.meReturns(expired);
      c.onAppPaused();
      f.now = f.now.add(const Duration(minutes: 6));
      await c.onAppResumed();
      await c.unlockWithFaceId();
      verify(() => f.api.me()).called(1);
      expect(c.state, AuthSubscriptionInactive(expired));
    });

    test('в основном режиме возврат из фона /me не просит', () async {
      f.meReturns(profileWith(SubscriptionStatus.active));
      final ok = await started(f);
      clearInteractions(f.api);
      ok.onAppPaused();
      await ok.onAppResumed();
      await ok.unlockWithFaceId();
      verifyNever(() => f.api.me());
    });
  });
}
