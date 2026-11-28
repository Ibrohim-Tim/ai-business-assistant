import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/subscription/data/subscription_models.dart';
import 'package:flutter_bloc/flutter_bloc.dart' show Change;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';

// Приветствие после активации: выставляется ДО AuthAuthenticated, живёт только в памяти для одной активации (само имя лежит в Keychain, см. auth_cubit_first_name_test), отдаётся один раз и
// сбрасывается выходом, концом сессии, повторной блокировкой и любой загрузкой профиля не после активации. Имена выдуманные.

const String _name = 'Алексей';
final String _code = ['ABCD', 'EFGH', 'JKLM'].join('-'); // выдуманный код

ActivatedSession _session(String? firstName) => ActivatedSession(
  token: newToken,
  clientId: 'client-1',
  expiresAt: DateTime.utc(2027),
  firstName: firstName,
);

/// Cubit, который в момент перехода в [AuthAuthenticated] запоминает, ждёт ли уже приветствие.
class _Spy extends AuthCubit {
  _Spy({
    required super.tokens,
    required super.names,
    required super.marker,
    required super.pins,
    required super.hasher,
    required super.biometrics,
    required super.api,
    super.clock,
  });

  final List<(String, bool)> seen = [];

  @override
  void onChange(Change<AuthState> change) {
    seen.add((change.nextState.runtimeType.toString(), hasWelcome));
    super.onChange(change);
  }
}

void main() {
  setUpAll(() => registerFallbackValue(''));

  late AuthFixture f;
  setUp(() => f = AuthFixture(stored: null, firstRun: false));

  void activationReturns(String? firstName) => when(
    () => f.api.activate(
      code: any(named: 'code'),
      deviceLabel: any(named: 'deviceLabel'),
    ),
  ).thenAnswer((_) async => _session(firstName));

  Future<AuthCubit> activated({String? firstName = _name}) async {
    activationReturns(firstName);
    // у телефона есть Face ID, собственник включил его: блокировка потом идёт через Face ID
    when(() => f.biometrics.canUseFaceId()).thenAnswer((_) async => true);
    final c = f.cubit();
    await c.startUnlocked();
    expect(c.state, const AuthNeedsCode());
    expect(
      await activateFully(c, code: _code, deviceLabel: 'iOS', faceId: true),
      ActivationOutcome.success,
    );
    return c;
  }

  group('после активации', () {
    test('с именем: приветствие ждёт показа и отдаётся один раз', () async {
      final c = await activated();
      expect(c.state, isA<AuthAuthenticated>());
      expect(c.hasWelcome, isTrue);
      final welcome = c.takeWelcome();
      expect(welcome, isNotNull);
      expect(welcome!.firstName, _name);
      expect(c.hasWelcome, isFalse);
      expect(c.takeWelcome(), isNull, reason: 'одноразовое');
      await c.close();
    });

    test(
      'без имени (нет first_name): приветствие есть, имени в нём нет',
      () async {
        final c = await activated(firstName: null);
        final welcome = c.takeWelcome();
        expect(welcome, isNotNull);
        expect(welcome!.hasName, isFalse);
        expect(welcome.firstName, isNull);
        await c.close();
      },
    );

    test(
      'приветствие выставлено ДО того, как состояние стало AuthAuthenticated',
      () async {
        activationReturns(_name);
        final spy = _Spy(
          tokens: f.tokens,
          names: f.names,
          marker: f.marker,
          pins: f.pins,
          hasher: f.hasher,
          biometrics: f.biometrics,
          api: f.api,
          clock: () => f.now,
        );
        await spy.startUnlocked();
        await activateFully(spy, code: _code, deviceLabel: 'iOS');
        final authenticated = spy.seen.where(
          (e) => e.$1 == 'AuthAuthenticated',
        );
        expect(authenticated, hasLength(1));
        expect(
          authenticated.single.$2,
          isTrue,
          reason: 'роутер строит «Обзор» в тот же момент: приветствие должно уже ждать',
        );
        // и раньше (пока идёт загрузка профиля) оно тоже уже есть
        expect(spy.seen.firstWhere((e) => e.$1 == 'AuthConnecting').$2, isTrue);
        await spy.close();
      },
    );

    test('имя не попадает в хранилище токена и признак установки: в них пишется только токен (само имя лежит в FirstNameStore)', () async {
      final c = await activated();
      final written = verify(() => f.tokens.write(captureAny())).captured;
      expect(written, [newToken]);
      verifyNever(() => f.marker.set());
      await c.close();
    });

    test('состояние и сообщения не содержат имени', () async {
      final c = await activated();
      expect(c.state.toString(), isNot(contains(_name)));
      expect(
        (c.state as AuthAuthenticated).profile.toString(),
        isNot(contains(_name)),
      );
      expect(c.takeWelcome().toString(), isNot(contains(_name)));
      await c.close();
    });
  });

  group('приветствия нет без активации', () {
    test('обычный запуск и разблокировка (start/unlock): полного приветствия нет, есть только короткое (returning)', () async {
      f = AuthFixture(); // токен в Keychain
      final c = f.cubit();
      await c.startUnlocked();
      expect(c.state, isA<AuthAuthenticated>());
      expect(
        c.takeWelcome(),
        isNull,
        reason: 'после разблокировки приветствие это сам экран кода',
      );
      expect(c.takeWelcome(), isNull);
      await c.close();
    });

    test(
      '«Повторить» после сбоя загрузки профиля приветствия не даёт',
      () async {
        activationReturns(_name);
        f.meThrows(const ApiNetworkError());
        final c = f.cubit();
        await c.startUnlocked();
        await activateFully(c, code: _code, deviceLabel: 'iOS');
        expect(c.state, const AuthUnavailable(UnavailableReason.network));
        expect(
          c.hasWelcome,
          isFalse,
          reason: 'сбой загрузки отменяет приветствие',
        );
        f.meReturns(testProfile);
        await c.retry();
        expect(c.state, isA<AuthAuthenticated>());
        expect(c.hasWelcome, isFalse);
        expect(c.takeWelcome(), isNull);
        await c.close();
      },
    );

    test('подписка не действует после активации: приветствия нет, и оплата его не вернёт', () async {
      activationReturns(_name);
      f.meReturns(profileWith(SubscriptionStatus.expired));
      final c = f.cubit();
      await c.startUnlocked();
      await activateFully(c, code: _code, deviceLabel: 'iOS');
      expect(c.state, isA<AuthSubscriptionInactive>());
      expect(c.hasWelcome, isFalse);
      f.meReturns(profileWith(SubscriptionStatus.active));
      await c.checkPayment();
      expect(c.state, isA<AuthAuthenticated>());
      expect(c.hasWelcome, isFalse);
      await c.close();
    });

    test('неудачные активации приветствия не оставляют', () async {
      final c = f.cubit();
      await c.startUnlocked();
      when(
        () => f.api.activate(
          code: any(named: 'code'),
          deviceLabel: any(named: 'deviceLabel'),
        ),
      ).thenAnswer((_) async => throw const ApiUnauthorized());
      expect(
        await activateFully(c, code: _code, deviceLabel: 'iOS'),
        ActivationOutcome.invalidCode,
      );
      expect(c.hasWelcome, isFalse);
      // токен не удалось сохранить: вход не выполнен, приветствия нет
      activationReturns(_name);
      when(() => f.tokens.write(any()))
          .thenAnswer((_) async => throw Exception('x'));
      expect(
        await activateFully(c, code: _code, deviceLabel: 'iOS'),
        ActivationOutcome.storageFailed,
      );
      expect(c.hasWelcome, isFalse);
      await c.close();
    });
  });

  group('приветствие сбрасывается', () {
    test('выходом', () async {
      final c = await activated();
      await c.logout();
      expect(c.state, isA<AuthNeedsCode>());
      expect(c.hasWelcome, isFalse);
      await c.close();
    });

    test('концом сессии (401): expireSession', () async {
      final c = await activated();
      await c.expireSession();
      expect(c.state, const AuthNeedsCode(notice: AuthNotice.sessionExpired));
      expect(c.hasWelcome, isFalse);
      await c.close();
    });

    test('повторной блокировкой после долгого фона', () async {
      final c = await activated();
      // токен после активации лежит в Keychain: Face ID его вернёт
      when(() => f.tokens.read()).thenAnswer((_) async => newToken);
      c.onAppPaused();
      f.now = f.now.add(const Duration(minutes: 6));
      await c.onAppResumed();
      await c.unlockWithFaceId();
      // после разблокировки Face ID полного приветствия нет: прежнее (после активации) сброшено, есть только короткое
      expect(c.state, isA<AuthAuthenticated>());
      expect(
        c.takeWelcome(),
        isNull,
        reason: 'после разблокировки приветствие это сам экран кода',
      );
      await c.close();
    });

    test('повторная блокировка сбрасывает приветствие сразу, а не только после Face ID', () async {
      final c = await activated();
      // Face ID не пройден: приложение остаётся на экране блокировки, приветствия на нём уже нет
      f.faceIdReturns([UnlockResult.cancelled]);
      c.onAppPaused();
      f.now = f.now.add(const Duration(minutes: 6));
      await c.onAppResumed();
      await c.unlockWithFaceId();
      expect(c.state, isA<AuthLocked>());
      expect(c.hasWelcome, isFalse);
      await c.close();
    });

    test('после показа (takeWelcome) нового не появляется', () async {
      final c = await activated();
      c.takeWelcome();
      await c.checkPayment(); // не на экране оплаты: ничего не делает
      c.onAppPaused();
      f.now = f.now.add(const Duration(minutes: 1));
      await c.onAppResumed();
      await c.unlockWithFaceId();
      expect(c.hasWelcome, isFalse);
      await c.close();
    });
  });

  group('перезапуск приложения', () {
    test('новый Cubit с токеном в Keychain: блокировка и Обзор, полного приветствия нет (короткое есть)', () async {
      final first = await activated();
      await first.close();
      // «перезапуск»: новый процесс, токен лежит в Keychain
      when(() => f.tokens.read()).thenAnswer((_) async => newToken);
      f.faceIdReturns([UnlockResult.success]);
      final second = f.cubit();
      await second.startUnlocked();
      expect(second.state, isA<AuthAuthenticated>());
      expect(
        second.takeWelcome(),
        isNull,
        reason: 'после разблокировки приветствие это сам экран кода',
      );
      await second.close();
    });

    test('новый Cubit без токена: экран кода без приветствия', () async {
      final first = await activated();
      await first.close();
      when(() => f.tokens.read()).thenAnswer((_) async => null);
      final second = f.cubit();
      await second.startUnlocked();
      expect(second.state, const AuthNeedsCode());
      expect(second.hasWelcome, isFalse);
      await second.close();
    });
  });
}
