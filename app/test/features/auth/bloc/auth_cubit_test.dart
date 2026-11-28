import 'dart:async';

import 'package:app/core/network/api_client.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/core/storage/token_store.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';

const unlockedSequence = <AuthState>[
  AuthLocked(faceId: true),
  AuthLocked(busy: true, faceId: true),
  AuthConnecting(),
  AuthAuthenticated(testProfile),
];

void main() {
  setUpAll(() => registerFallbackValue(''));

  late AuthFixture f;
  setUp(() => f = AuthFixture());

  group('запуск', () {
    blocTest<AuthCubit, AuthState>(
      'первый запуск: токен стирается, и только потом ставится признак',
      setUp: () => f = AuthFixture(stored: null, firstRun: true),
      build: () => f.cubit(),
      act: (c) => c.startUnlocked(),
      expect: () => [const AuthNeedsCode()],
      verify: (_) {
        verifyInOrder([
          () => f.marker.isSet(),
          () => f.tokens.delete(),
          () => f.marker.set(),
        ]);
      },
    );

    blocTest<AuthCubit, AuthState>(
      'если стереть токен не удалось, признак не ставится и в Keychain не заходим',
      setUp: () {
        f = AuthFixture(firstRun: true);
        when(() => f.tokens.delete()).thenAnswer(
          (_) async =>
              throw const TokenStoreException(TokenStoreOperation.delete),
        );
      },
      build: () => f.cubit(),
      act: (c) => c.startUnlocked(),
      expect: () => [const AuthUnavailable(UnavailableReason.storage)],
      verify: (c) {
        verifyNever(() => f.marker.set());
        verifyNever(() => f.tokens.read());
        expect(c.token, isNull);
      },
    );

    blocTest<AuthCubit, AuthState>(
      'не первый запуск: токен не стирается',
      build: () => f.cubit(),
      act: (c) => c.startUnlocked(),
      verify: (_) {
        verifyNever(() => f.tokens.delete());
        verifyNever(() => f.marker.set());
      },
    );

    blocTest<AuthCubit, AuthState>(
      'токена нет: экран кода без пояснения',
      setUp: () => f = AuthFixture(stored: null),
      build: () => f.cubit(),
      act: (c) => c.startUnlocked(),
      expect: () => [const AuthNeedsCode()],
      verify: (_) => verifyNever(
        () => f.biometrics.authenticate(reason: any(named: 'reason')),
      ),
    );

    blocTest<AuthCubit, AuthState>(
      'токен есть: блокировка, Face ID, токен в памяти, /me, вход',
      build: () => f.cubit(),
      act: (c) => c.startUnlocked(),
      expect: () => unlockedSequence,
      verify: (c) {
        expect(c.token, storedToken);
        verifyInOrder([
          () => f.tokens.read(),
          () => f.biometrics.authenticate(reason: any(named: 'reason')),
          () => f.tokens.read(),
          () => f.api.me(),
        ]);
      },
    );

    blocTest<AuthCubit, AuthState>(
      'пока Face ID не пройден, токена в памяти нет, /me не вызывается',
      setUp: () => f.faceIdReturns([UnlockResult.cancelled]),
      build: () => f.cubit(),
      act: (c) => c.startUnlocked(),
      expect: () => [
        const AuthLocked(faceId: true),
        const AuthLocked(busy: true, faceId: true),
        const AuthLocked(faceId: true),
      ],
      verify: (c) {
        expect(c.token, isNull);
        verify(() => f.tokens.read()).called(1);
        verifyNever(() => f.api.me());
      },
    );

    blocTest<AuthCubit, AuthState>(
      '«слишком много попыток»: кнопка Face ID скрыта, повторный запрос системе не уходит',
      setUp: () =>
          f.faceIdReturns([UnlockResult.lockedOut, UnlockResult.success]),
      build: () => f.cubit(),
      act: (c) async {
        await c.startUnlocked();
        await c.unlockWithFaceId();
      },
      expect: () => [
        const AuthLocked(faceId: true),
        const AuthLocked(busy: true, faceId: true),
        const AuthLocked(),
      ],
      verify: (c) {
        expect(c.token, isNull);
        verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
            .called(1);
      },
    );

    blocTest<AuthCubit, AuthState>(
      'Face ID отменён: остаёмся на блокировке, «Повторить» разблокирует',
      setUp: () =>
          f.faceIdReturns([UnlockResult.cancelled, UnlockResult.success]),
      build: () => f.cubit(),
      act: (c) async {
        await c.startUnlocked();
        await c.unlockWithFaceId();
      },
      expect: () => [
        const AuthLocked(faceId: true),
        const AuthLocked(busy: true, faceId: true),
        const AuthLocked(faceId: true),
        const AuthLocked(busy: true, faceId: true),
        const AuthConnecting(),
        const AuthAuthenticated(testProfile),
      ],
      verify: (c) => expect(c.token, storedToken),
    );

    blocTest<AuthCubit, AuthState>(
      'Face ID недоступен на телефоне: остаётся экран кода, в счётчик это не идёт',
      setUp: () => f.faceIdReturns([UnlockResult.unavailable]),
      build: () => f.cubit(),
      act: (c) => c.startUnlocked(),
      expect: () => [
        const AuthLocked(faceId: true),
        const AuthLocked(busy: true, faceId: true),
        const AuthLocked(faceId: true),
      ],
      verify: (_) => expect(f.pins.failures, 0),
    );

    blocTest<AuthCubit, AuthState>(
      'unlock во время запроса Face ID второй запрос не запускает',
      setUp: () {
        final gate = Completer<UnlockResult>();
        when(() => f.biometrics.authenticate(reason: any(named: 'reason')))
            .thenAnswer((_) => gate.future);
        addTearDown(
          () => gate.isCompleted ? null : gate.complete(UnlockResult.cancelled),
        );
      },
      build: () => f.cubit(),
      act: (c) {
        unawaited(c.startUnlocked());
        return Future(() async {
          await c.unlockWithFaceId();
          await c.unlockWithFaceId();
        });
      },
      verify: (_) =>
          verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
              .called(1),
    );

    blocTest<AuthCubit, AuthState>(
      '/me вернул 401: токен стёрт, экран кода «сессия закончилась»',
      setUp: () => f.meThrows(const ApiUnauthorized()),
      build: () => f.cubit(),
      act: (c) => c.startUnlocked(),
      expect: () => [
        const AuthLocked(faceId: true),
        const AuthLocked(busy: true, faceId: true),
        const AuthConnecting(),
        const AuthNeedsCode(notice: AuthNotice.sessionExpired),
      ],
      verify: (c) {
        verify(() => f.tokens.delete()).called(1);
        expect(c.token, isNull);
      },
    );

    blocTest<AuthCubit, AuthState>(
      'нет сети: экран повтора, токен в Keychain цел, «Повторить» загружает профиль',
      setUp: () {
        var calls = 0;
        when(() => f.api.me()).thenAnswer((_) async {
          if (calls++ == 0) throw const ApiNetworkError();
          return testProfile;
        });
      },
      build: () => f.cubit(),
      act: (c) async {
        await c.startUnlocked();
        expect(c.state, const AuthUnavailable(UnavailableReason.network));
        expect(c.token, storedToken);
        verifyNever(() => f.tokens.delete());
        await c.retry();
      },
      expect: () => [
        const AuthLocked(faceId: true),
        const AuthLocked(busy: true, faceId: true),
        const AuthConnecting(),
        const AuthUnavailable(UnavailableReason.network),
        const AuthConnecting(),
        const AuthAuthenticated(testProfile),
      ],
      verify: (_) => verify(() => f.api.me()).called(2),
    );

    blocTest<AuthCubit, AuthState>(
      'таймаут тоже «нет связи», 5xx — «сервер недоступен»; токен цел',
      build: () => f.cubit(),
      act: (c) async {
        f.meThrows(const ApiTimeout());
        await c.startUnlocked();
        expect(c.state, const AuthUnavailable(UnavailableReason.network));
        f.meThrows(const ApiServerError(503));
        await c.retry();
        expect(c.state, const AuthUnavailable(UnavailableReason.server));
        f.meThrows(const ApiRateLimited());
        await c.retry();
        expect(c.state, const AuthUnavailable(UnavailableReason.server));
        verifyNever(() => f.tokens.delete());
      },
    );

    blocTest<AuthCubit, AuthState>(
      'Keychain не читается при запуске: экран повтора, «Повторить» запускает заново',
      setUp: () {
        var calls = 0;
        when(() => f.tokens.read()).thenAnswer((_) async {
          if (calls++ == 0) {
            throw const TokenStoreException(TokenStoreOperation.read);
          }
          return storedToken;
        });
      },
      build: () => f.cubit(),
      act: (c) async {
        await c.startUnlocked();
        expect(c.state, const AuthUnavailable(UnavailableReason.storage));
        await c.retry();
        await c.unlockWithFaceId();
      },
      expect: () => [
        const AuthUnavailable(UnavailableReason.storage),
        const AuthStarting(),
        ...unlockedSequence,
      ],
    );

    blocTest<AuthCubit, AuthState>(
      'Keychain не читается после Face ID: экран повтора, в память ничего не попало',
      setUp: () {
        var calls = 0;
        when(() => f.tokens.read()).thenAnswer((_) async {
          if (calls++ == 1) {
            throw const TokenStoreException(TokenStoreOperation.read);
          }
          return storedToken;
        });
      },
      build: () => f.cubit(),
      act: (c) => c.startUnlocked(),
      expect: () => [
        const AuthLocked(faceId: true),
        const AuthLocked(busy: true, faceId: true),
        const AuthUnavailable(UnavailableReason.storage),
      ],
      verify: (c) => expect(c.token, isNull),
    );

    blocTest<AuthCubit, AuthState>(
      'токен пропал из Keychain после Face ID (сняли код-пароль): экран кода',
      setUp: () {
        var calls = 0;
        when(() => f.tokens.read())
            .thenAnswer((_) async => calls++ == 0 ? storedToken : null);
      },
      build: () => f.cubit(),
      act: (c) => c.startUnlocked(),
      expect: () => [
        const AuthLocked(faceId: true),
        const AuthLocked(busy: true, faceId: true),
        const AuthNeedsCode(),
      ],
    );
  });

  group('повторная блокировка при возврате из фона', () {
    final t0 = DateTime.utc(2026, 11, 3, 12);

    Future<AuthCubit> signedIn() async {
      final c = f.cubit();
      addTearDown(c.close);
      f.now = t0;
      await c.startUnlocked();
      expect(c.state, const AuthAuthenticated(testProfile));
      return c;
    }

    test('ровно 5 минут и меньше: не блокируется', () async {
      final c = await signedIn();
      for (final d in [
        Duration.zero,
        const Duration(minutes: 1),
        const Duration(minutes: 5),
      ]) {
        f.now = t0;
        c.onAppPaused();
        f.now = t0.add(d);
        await c.onAppResumed();
        await c.unlockWithFaceId();
        expect(c.state, const AuthAuthenticated(testProfile), reason: '$d');
        expect(c.token, storedToken);
      }
      verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .called(1);
    });

    test('дольше 5 минут: токен убирается из памяти, нужен Face ID', () async {
      final c = await signedIn();
      f.faceIdReturns([UnlockResult.cancelled]);
      final states = <AuthState>[];
      final sub = c.stream.listen(states.add);

      c.onAppPaused();
      f.now = t0.add(const Duration(minutes: 5, seconds: 1));
      await c.onAppResumed();
      await c.unlockWithFaceId();
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(states, [
        const AuthLocked(faceId: true),
        const AuthLocked(busy: true, faceId: true),
        const AuthLocked(faceId: true),
      ]);
      expect(c.token, isNull);
      verifyNever(() => f.tokens.delete());
    });

    test('после блокировки Face ID возвращает в приложение', () async {
      final c = await signedIn();
      c.onAppPaused();
      f.now = t0.add(const Duration(hours: 1));
      await c.onAppResumed();
      await c.unlockWithFaceId();

      expect(c.state, const AuthAuthenticated(testProfile));
      expect(c.token, storedToken);
      verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .called(2);
    });

    test('в фон ушли без входа: ничего не происходит', () async {
      f = AuthFixture(stored: null);
      final c = f.cubit();
      addTearDown(c.close);
      await c.startUnlocked();
      final states = <AuthState>[];
      final sub = c.stream.listen(states.add);

      c.onAppPaused();
      f.now = t0.add(const Duration(hours: 2));
      await c.onAppResumed();
      await c.unlockWithFaceId();
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(states, isEmpty);
      expect(c.state, const AuthNeedsCode());
    });

    test('возврат без ухода в фон ничего не блокирует', () async {
      final c = await signedIn();
      f.now = t0.add(const Duration(hours: 5));
      await c.onAppResumed();
      await c.unlockWithFaceId();
      expect(c.state, const AuthAuthenticated(testProfile));
    });
  });

  group('401 от сервера', () {
    test('параллельные 401 приводят к одному сбросу', () async {
      var meStatus = 200;
      late final AuthCubit cubit;
      final client = ApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:8080'),
        httpClient: MockClient((request) async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return meStatus == 200
              ? http.Response(
                  '{"name":"ООО Ромашка","industry":"Розница"}',
                  200,
                  headers: {'content-type': 'application/json; charset=utf-8'},
                )
              : http.Response('{}', meStatus);
        }),
        readToken: () => cubit.token,
        onUnauthorized: () => cubit.sessionExpired(),
      );
      cubit = f.cubit(realApi: AuthApi(client));
      addTearDown(cubit.close);

      await cubit.startUnlocked();
      expect(cubit.state, isA<AuthAuthenticated>());

      final states = <AuthState>[];
      final sub = cubit.stream.listen(states.add);
      meStatus = 401;
      final api = AuthApi(client);
      final results = await Future.wait([
        for (var i = 0; i < 5; i++)
          api.me().then<Object?>((_) => null, onError: (Object e) => e),
      ]);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(results, everyElement(isA<ApiUnauthorized>()));
      expect(states, [const AuthNeedsCode(notice: AuthNotice.sessionExpired)]);
      verify(() => f.tokens.delete()).called(1);
      expect(cubit.token, isNull);
    });

    test('сброс сессии без токена в памяти ничего не делает', () async {
      final c = f.cubit();
      addTearDown(c.close);
      await c.expireSession();
      expect(c.state, const AuthStarting());
      verifyNever(() => f.tokens.delete());
    });
  });

  group('активация', () {
    const code = 'ABCD-EFGH-JKLM';

    blocTest<AuthCubit, AuthState>(
      'успех: токен сохранён до входа, дальше создание кода, /me только после кода',
      setUp: () => f = AuthFixture(stored: null, withPin: false),
      build: () => f.cubit(),
      act: (c) async {
        await c.startUnlocked();
        final outcome = await c.activate(
          code: code,
          deviceLabel: 'iOS · iPhone',
        );
        expect(outcome, ActivationOutcome.success);
        verifyNever(() => f.api.me());
        await completePinSetup(c);
      },
      expect: () => [
        const AuthNeedsCode(),
        const AuthCreatingPin(),
        const AuthConfirmingPin(),
        const AuthConnecting(),
        const AuthAuthenticated(testProfile),
      ],
      verify: (c) {
        expect(c.token, newToken);
        verifyInOrder([
          () => f.api.activate(code: code, deviceLabel: 'iOS · iPhone'),
          () => f.tokens.write(newToken),
          () => f.api.me(),
        ]);
      },
    );

    blocTest<AuthCubit, AuthState>(
      'телефон без код-пароля и без биометрии: активация проходит, телефон ни о чём не спрашивается',
      setUp: () => f = AuthFixture(stored: null, withPin: false),
      build: () => f.cubit(),
      act: (c) async {
        await c.startUnlocked();
        expect(
          await c.activate(code: code, deviceLabel: 'x'),
          ActivationOutcome.success,
        );
      },
      expect: () => [const AuthNeedsCode(), const AuthCreatingPin()],
      verify: (c) {
        verifyNever(() => f.biometrics.canUseFaceId());
        verifyNever(
          () => f.biometrics.authenticate(reason: any(named: 'reason')),
        );
        verify(() => f.tokens.write(newToken)).called(1);
      },
    );

    blocTest<AuthCubit, AuthState>(
      'сбой записи в Keychain: вход не выполнен, токена в памяти нет, /me не вызывается',
      setUp: () {
        f = AuthFixture(stored: null);
        when(() => f.tokens.write(any())).thenAnswer(
          (_) async =>
              throw const TokenStoreException(TokenStoreOperation.write),
        );
      },
      build: () => f.cubit(),
      act: (c) async {
        await c.startUnlocked();
        expect(
          await c.activate(code: code, deviceLabel: 'x'),
          ActivationOutcome.storageFailed,
        );
      },
      expect: () => [const AuthNeedsCode()],
      verify: (c) {
        expect(c.token, isNull);
        expect(c.state, const AuthNeedsCode());
        verifyNever(() => f.api.me());
      },
    );

    final failures = <String, (ApiException, ActivationOutcome)>{
      '401 — неверный код': (
        const ApiUnauthorized(),
        ActivationOutcome.invalidCode,
      ),
      '429 — лимит': (const ApiRateLimited(), ActivationOutcome.rateLimited),
      'нет сети': (const ApiNetworkError(), ActivationOutcome.networkError),
      'таймаут': (const ApiTimeout(), ActivationOutcome.timeout),
      '500': (const ApiServerError(500), ActivationOutcome.serverError),
      '400': (const ApiRejected(400), ActivationOutcome.unexpected),
      '413': (const ApiRejected(413), ActivationOutcome.unexpected),
      '302': (const ApiRedirect(302), ActivationOutcome.unexpected),
      'битый ответ': (const ApiBadResponse(), ActivationOutcome.unexpected),
    };
    for (final entry in failures.entries) {
      test('отказ сервера: ${entry.key}', () async {
        f = AuthFixture(stored: null);
        when(
          () => f.api.activate(
            code: any(named: 'code'),
            deviceLabel: any(named: 'deviceLabel'),
          ),
        ).thenAnswer((_) async => throw entry.value.$1);
        final c = f.cubit();
        addTearDown(c.close);
        await c.startUnlocked();

        expect(await c.activate(code: code, deviceLabel: 'x'), entry.value.$2);

        expect(c.state, const AuthNeedsCode());
        expect(c.token, isNull);
        verifyNever(() => f.tokens.write(any()));
      });
    }
  });

  group('сбой записи в Keychain: отзыв выданного токена', () {
    String? tokenSeenByLogout;

    Future<AuthCubit> cubitWithFailingWrite({
      Future<void> Function()? onLogout,
    }) async {
      f = AuthFixture(stored: null);
      tokenSeenByLogout = null;
      when(() => f.tokens.write(any())).thenAnswer(
        (_) async => throw const TokenStoreException(TokenStoreOperation.write),
      );
      final c = f.cubit();
      addTearDown(c.close);
      when(() => f.api.logout()).thenAnswer((_) async {
        tokenSeenByLogout = c.token;
        if (onLogout != null) await onLogout();
      });
      await c.startUnlocked();
      return c;
    }

    test(
      'отзыв вызван с выданным токеном, после него токена в памяти нет',
      () async {
        final c = await cubitWithFailingWrite();
        final states = <AuthState>[];
        final sub = c.stream.listen(states.add);

        final outcome = await c.activate(
          code: 'ABCDEFGHJKLM',
          deviceLabel: 'x',
        );
        await Future<void>.delayed(Duration.zero);
        await sub.cancel();

        expect(outcome, ActivationOutcome.storageFailed);
        verify(() => f.api.logout()).called(1);
        expect(tokenSeenByLogout, newToken);
        expect(c.token, isNull);
        expect(states, isEmpty);
        expect(c.state, const AuthNeedsCode());
        verifyNever(() => f.tokens.delete());
      },
    );

    test('отзыв идёт после неудачной записи, а вход не выполняется', () async {
      final c = await cubitWithFailingWrite();
      await c.activate(code: 'ABCDEFGHJKLM', deviceLabel: 'x');

      verifyInOrder([
        () => f.api.activate(code: 'ABCDEFGHJKLM', deviceLabel: 'x'),
        () => f.tokens.write(newToken),
        () => f.api.logout(),
      ]);
      verifyNever(() => f.api.me());
    });

    test(
      'сервер недоступен или отказал: исход прежний, состояние не меняется',
      () async {
        for (final error in <ApiException>[
          const ApiNetworkError(),
          const ApiTimeout(),
          const ApiServerError(500),
          const ApiUnauthorized(),
          const ApiRateLimited(),
          const ApiRejected(400),
        ]) {
          final c = await cubitWithFailingWrite(
            onLogout: () async => throw error,
          );
          final states = <AuthState>[];
          final sub = c.stream.listen(states.add);

          final outcome = await c.activate(
            code: 'ABCDEFGHJKLM',
            deviceLabel: 'x',
          );
          await Future<void>.delayed(Duration.zero);
          await sub.cancel();

          expect(outcome, ActivationOutcome.storageFailed, reason: '$error');
          expect(states, isEmpty, reason: '$error');
          expect(c.state, const AuthNeedsCode(), reason: '$error');
          expect(c.token, isNull, reason: '$error');
          verifyNever(() => f.tokens.delete());
        }
      },
    );

    test('401 на отзыв через настоящий хук не показывает «Сессия закончилась»', () async {
      f = AuthFixture(stored: null);
      when(() => f.tokens.write(any())).thenAnswer(
        (_) async => throw const TokenStoreException(TokenStoreOperation.write),
      );
      final requests = <http.Request>[];
      late final AuthCubit cubit;
      final client = ApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:8080'),
        httpClient: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/v1/auth/activate') {
            return http.Response(
              '{"token":"$newToken","client_id":"c1","expires_at":"2027-01-01T00:00:00Z"}',
              200,
            );
          }
          return http.Response('{"error":"unauthorized"}', 401);
        }),
        readToken: () => cubit.token,
        onUnauthorized: () => cubit.sessionExpired(),
      );
      cubit = f.cubit(realApi: AuthApi(client));
      addTearDown(cubit.close);
      await cubit.startUnlocked();
      final states = <AuthState>[];
      final sub = cubit.stream.listen(states.add);

      final outcome = await cubit.activate(
        code: 'ABCDEFGHJKLM',
        deviceLabel: 'x',
      );
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(outcome, ActivationOutcome.storageFailed);
      expect(states, isEmpty);
      expect(cubit.state, const AuthNeedsCode());
      verifyNever(() => f.tokens.delete());
      final logout = requests.singleWhere(
        (r) => r.url.path == '/v1/auth/logout',
      );
      expect(logout.headers['authorization'], 'Bearer $newToken');

      // токена не осталось нигде: защищённый запрос теперь даже не уходит
      requests.clear();
      await expectLater(AuthApi(client).me(), throwsA(isA<ApiUnauthorized>()));
      expect(requests, isEmpty);
      expect(cubit.token, isNull);
    });

    test('в остальных исходах отзыв не вызывается', () async {
      f = AuthFixture(stored: null);
      final ok = f.cubit();
      addTearDown(ok.close);
      await ok.startUnlocked();
      expect(
        await ok.activate(code: 'ABCDEFGHJKLM', deviceLabel: 'x'),
        ActivationOutcome.success,
      );
      verifyNever(() => f.api.logout());

      f = AuthFixture(stored: null);
      when(
        () => f.api.activate(
          code: any(named: 'code'),
          deviceLabel: any(named: 'deviceLabel'),
        ),
      ).thenAnswer((_) async => throw const ApiUnauthorized());
      final invalid = f.cubit();
      addTearDown(invalid.close);
      await invalid.startUnlocked();
      expect(
        await invalid.activate(code: 'ABCDEFGHJKLM', deviceLabel: 'x'),
        ActivationOutcome.invalidCode,
      );
      verifyNever(() => f.api.logout());
    });
  });

  group('выход', () {
    Future<AuthCubit> signedIn() async {
      final c = f.cubit();
      addTearDown(c.close);
      await c.startUnlocked();
      clearInteractions(f.tokens);
      clearInteractions(f.api);
      return c;
    }

    test(
      'сервер подтвердил: токен отозван и стёрт, экран кода без пояснения',
      () async {
        final c = await signedIn();
        await c.logout();

        expect(c.state, const AuthNeedsCode());
        expect(c.token, isNull);
        verifyInOrder([() => f.api.logout(), () => f.tokens.delete()]);
      },
    );

    test('запрос не прошёл: токен на устройстве всё равно стёрт', () async {
      for (final error in <ApiException>[
        const ApiNetworkError(),
        const ApiTimeout(),
        const ApiServerError(500),
      ]) {
        f = AuthFixture();
        when(() => f.api.logout()).thenAnswer((_) async => throw error);
        final c = await signedIn();

        await c.logout();

        expect(
          c.state,
          const AuthNeedsCode(notice: AuthNotice.signedOutServerUnconfirmed),
          reason: '$error',
        );
        expect(c.token, isNull);
        verify(() => f.tokens.delete()).called(1);
      }
    });

    test(
      'сервер ответил 401: токен уже не действует, это обычный выход',
      () async {
        final c = await signedIn();
        when(() => f.api.logout())
            .thenAnswer((_) async => throw const ApiUnauthorized());
        await c.logout();

        expect(c.state, const AuthNeedsCode());
        verify(() => f.tokens.delete()).called(1);
      },
    );

    test(
      '401 уже сбросил сессию хуком: стирание не повторяется, пояснения нет',
      () async {
        final c = await signedIn();
        when(() => f.api.logout()).thenAnswer((_) async {
          c.sessionExpired();
          throw const ApiUnauthorized();
        });
        await c.logout();

        expect(c.state, const AuthNeedsCode());
        verify(() => f.tokens.delete()).called(1);
      },
    );

    test('стереть токен на устройстве не удалось: пояснение, токен из памяти убран', () async {
      final c = await signedIn();
      when(() => f.tokens.delete()).thenAnswer(
        (_) async =>
            throw const TokenStoreException(TokenStoreOperation.delete),
      );
      await c.logout();

      expect(
        c.state,
        const AuthNeedsCode(notice: AuthNotice.signedOutTokenNotWiped),
      );
      expect(c.token, isNull);
    });

    test('токен не должен остаться после выхода ни в каком случае', () async {
      final c = await signedIn();
      when(() => f.api.logout())
          .thenAnswer((_) async => throw const ApiNetworkError());
      when(() => f.tokens.delete()).thenAnswer(
        (_) async =>
            throw const TokenStoreException(TokenStoreOperation.delete),
      );
      await c.logout();
      expect(c.token, isNull);
    });
  });
}
