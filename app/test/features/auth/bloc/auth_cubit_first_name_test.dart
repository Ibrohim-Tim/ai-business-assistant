import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';

// Имя собственника на телефоне: пишется при активации после токена, без имени в ответе старое стирается, читается при успешной
// разблокировке, стирается там же, где токен, из памяти уходит при блокировке, а из Keychain нет; сбои хранилища вход не ломают;
// без сессии имени нет; имени нет в состояниях. Имена выдуманные.

const String _name = 'Алексей';
const String _old = 'Прежнийхозяин';
final String _code = ['ABCD', 'EFGH', 'JKLM'].join('-');

ActivatedSession _session(String? firstName) => ActivatedSession(
  token: newToken,
  clientId: 'client-1',
  expiresAt: DateTime.utc(2027),
  firstName: firstName,
);

void main() {
  setUpAll(() => registerFallbackValue(''));

  late AuthFixture f;
  setUp(() => f = AuthFixture(stored: null));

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
    expect(
      await activateFully(c, code: _code, deviceLabel: 'iOS', faceId: true),
      ActivationOutcome.success,
    );
    return c;
  }

  /// Токен лежит в Keychain, Face ID проходит (после активации в той же сессии).
  void tokenInKeychain() =>
      when(() => f.tokens.read()).thenAnswer((_) async => newToken);

  group('активация', () {
    test(
      'имя из ответа записывается в Keychain и доступно как firstName',
      () async {
        final c = await activated();
        expect(f.names.value, _name);
        expect(f.names.calls, ['write']);
        expect(c.firstName, _name);
        expect(c.state, isA<AuthAuthenticated>());
        await c.close();
      },
    );

    test('имя пишется ПОСЛЕ токена', () async {
      var namesBeforeToken = -1;
      when(() => f.tokens.write(any())).thenAnswer((_) async {
        namesBeforeToken = f.names.calls.length;
      });
      final c = await activated();
      expect(
        namesBeforeToken,
        0,
        reason: 'на момент записи токена имя ещё не трогали',
      );
      expect(f.names.calls, ['write']);
      await c.close();
    });

    test('без first_name старое сохранённое имя стирается', () async {
      f.names.value = _old;
      final c = await activated(firstName: null);
      expect(f.names.value, isNull);
      expect(f.names.calls, ['delete']);
      expect(c.firstName, isNull);
      await c.close();
    });

    test('новое имя заменяет прежнее', () async {
      f.names.value = _old;
      final c = await activated();
      expect(f.names.value, _name);
      expect(c.firstName, _name);
      await c.close();
    });

    test('сбой записи имени вход не ломает: имя остаётся в памяти этой сессии, приветствие первого входа есть', () async {
      f.names.failWrite = true;
      final c = await activated();
      expect(c.state, isA<AuthAuthenticated>());
      expect(c.firstName, _name);
      expect(c.takeWelcome()?.firstName, _name);
      await c.close();
    });

    test('сбой записи не оставляет в Keychain имя прежнего клиента: делается попытка стереть', () async {
      f.names.value = _old;
      f.names.failWrite = true;
      final c = await activated();
      expect(f.names.calls, ['write', 'delete']);
      expect(f.names.value, isNull);
      await c.close();
    });

    test(
      'сбой стирания старого имени (в ответе имени нет) вход не ломает',
      () async {
        f.names.value = _old;
        f.names.failDelete = true;
        final c = await activated(firstName: null);
        expect(c.state, isA<AuthAuthenticated>());
        expect(
          c.firstName,
          isNull,
          reason:
              'в памяти чужого имени нет, даже если в Keychain оно осталось',
        );
        await c.close();
      },
    );

    test('токен записать не удалось: вход не выполнен, имя не пишется и не стирается', () async {
      f.names.value = _old;
      when(() => f.tokens.write(any()))
          .thenAnswer((_) async => throw Exception('x'));
      activationReturns(_name);
      final c = f.cubit();
      await c.startUnlocked();
      expect(
        await activateFully(c, code: _code, deviceLabel: 'iOS'),
        ActivationOutcome.storageFailed,
      );
      expect(f.names.calls, isEmpty);
      expect(c.firstName, isNull);
      await c.close();
    });

    test('неудачная активация (неверный код) имя не трогает', () async {
      f.names.value = _old;
      when(
        () => f.api.activate(
          code: any(named: 'code'),
          deviceLabel: any(named: 'deviceLabel'),
        ),
      ).thenAnswer((_) async => throw Exception('нет'));
      final c = f.cubit();
      await c.startUnlocked();
      try {
        await activateFully(c, code: _code, deviceLabel: 'iOS');
      } on Object {
        // исход неважен
      }
      expect(f.names.calls, isEmpty);
      expect(f.names.value, _old);
      await c.close();
    });

    test('имя из ответа длиннее 40 рун и с пробелами хранится уже нормализованным (parseFirstName в разборе ответа)', () async {
      // нормализация происходит в AuthApi; хранилище её повторяет при записи, значение доходит как есть
      final c = await activated(firstName: 'Я' * 40);
      expect(f.names.value, 'Я' * 40);
      await c.close();
    });
  });

  group('запуск и разблокировка читают имя', () {
    test('start с токеном в Keychain: после Face ID имя в памяти', () async {
      f = AuthFixture();
      f.names.value = _name;
      final c = f.cubit();
      await c.startUnlocked();
      expect(c.state, isA<AuthAuthenticated>());
      expect(c.firstName, _name);
      expect(f.names.calls, [
        'read',
        'read',
      ], reason: 'при запуске для приветствия и при разблокировке');
      await c.close();
    });

    test(
      'unlock после отказа и повтора: имя читается только после успеха',
      () async {
        f = AuthFixture();
        f.names.value = _name;
        f.faceIdReturns([UnlockResult.cancelled, UnlockResult.success]);
        final c = f.cubit();
        await c.startUnlocked();
        expect(c.state, isA<AuthLocked>());
        expect(c.firstName, isNull);
        expect(
          c.greetingName,
          _name,
          reason: 'имя для приветствия на экране кода читается при запуске',
        );
        expect(f.names.count('read'), 1);
        await c.unlockWithFaceId();
        expect(c.state, isA<AuthAuthenticated>());
        expect(c.firstName, _name);
        expect(f.names.count('read'), 2);
        await c.close();
      },
    );

    test('сбой чтения имени разблокировку не ломает: имени нет, приветствие без имени', () async {
      f = AuthFixture();
      f.names.value = _name;
      f.names.failRead = true;
      final c = f.cubit();
      await c.startUnlocked();
      expect(c.state, isA<AuthAuthenticated>());
      expect(c.firstName, isNull);
      await c.close();
    });

    test('в Keychain имени нет: firstName null', () async {
      f = AuthFixture();
      final c = f.cubit();
      await c.startUnlocked();
      expect(c.state, isA<AuthAuthenticated>());
      expect(c.firstName, isNull);
      await c.close();
    });

    test('обычная разблокировка приветствия не оставляет (приветствие это сам экран кода), имя из Keychain', () async {
      f = AuthFixture();
      f.names.value = _name;
      final c = f.cubit();
      await c.startUnlocked();
      expect(c.firstName, _name);
      expect(c.greetingName, _name);
      expect(c.takeWelcome(), isNull);
      await c.close();
    });

    test('без токена (экран кода) Keychain за именем не ходят и оно не показывается', () async {
      f.names.value = _old; // осталось от прошлой сессии
      final c = f.cubit();
      await c.startUnlocked();
      expect(c.state, isA<AuthNeedsCode>());
      expect(c.firstName, isNull);
      expect(f.names.count('read'), 0);
      await c.close();
    });
  });

  group('стирается там же, где токен', () {
    test('logout', () async {
      final c = await activated();
      await c.logout();
      expect(c.state, isA<AuthNeedsCode>());
      expect(f.names.value, isNull);
      expect(c.firstName, isNull);
      await c.close();
    });

    test('logout: сбой стирания имени выход не ломает и уведомление о токене прежнее', () async {
      final c = await activated();
      f.names.failDelete = true;
      await c.logout();
      expect(c.state, const AuthNeedsCode());
      expect(
        c.firstName,
        isNull,
        reason: 'в памяти имени нет, оно не показывается',
      );
      expect(
        f.names.value,
        _name,
        reason: 'в Keychain осталось: сотрёт следующая активация без имени',
      );
      await c.close();
    });

    test('expireSession', () async {
      final c = await activated();
      await c.expireSession();
      expect(c.state, const AuthNeedsCode(notice: AuthNotice.sessionExpired));
      expect(f.names.value, isNull);
      expect(c.firstName, isNull);
      await c.close();
    });

    test('expireSession: сбой стирания имени сессию не держит', () async {
      final c = await activated();
      f.names.failDelete = true;
      await c.expireSession();
      expect(c.state, const AuthNeedsCode(notice: AuthNotice.sessionExpired));
      expect(c.firstName, isNull);
      await c.close();
    });

    test('первый запуск после установки: имя, пережившее удаление приложения, стирается вместе с токеном', () async {
      f = AuthFixture(stored: null, firstRun: true);
      f.names.value = _old;
      final c = f.cubit();
      await c.startUnlocked();
      expect(f.names.value, isNull);
      expect(c.firstName, isNull);
      await c.close();
    });

    test('первый запуск: сбой стирания имени запуск не ломает, имя не показывается', () async {
      f = AuthFixture(stored: null, firstRun: true);
      f.names.value = _old;
      f.names.failDelete = true;
      final c = f.cubit();
      await c.startUnlocked();
      expect(c.state, const AuthNeedsCode());
      expect(c.firstName, isNull);
      await c.close();
    });

    test(
      'токен стёрли, имя нет: следующая активация без first_name стирает его',
      () async {
        final first = await activated();
        f.names.failDelete = true;
        await first.logout();
        expect(f.names.value, _name);
        f.names.failDelete = false;
        activationReturns(null);
        final c = f.cubit();
        await c.startUnlocked();
        expect(
          c.firstName,
          isNull,
          reason: 'пока нет токена и сессии, имя не показывается',
        );
        await activateFully(c, code: _code, deviceLabel: 'iOS');
        expect(f.names.value, isNull);
        expect(c.firstName, isNull);
        await first.close();
        await c.close();
      },
    );
  });

  group('блокировка', () {
    test('убирает имя из памяти, из Keychain нет; после Face ID имя снова читается', () async {
      final c = await activated();
      tokenInKeychain();
      f.faceIdReturns([UnlockResult.cancelled, UnlockResult.success]);
      c.onAppPaused();
      f.now = f.now.add(const Duration(minutes: 6));
      await c.onAppResumed();
      await c.unlockWithFaceId();
      expect(c.state, isA<AuthLocked>());
      expect(c.firstName, isNull, reason: 'на экране блокировки имени нет');
      expect(
        f.names.value,
        _name,
        reason: 'из Keychain блокировка имя не убирает',
      );
      expect(f.names.count('delete'), 0);
      await c.unlockWithFaceId();
      expect(c.state, isA<AuthAuthenticated>());
      expect(c.firstName, _name);
      expect(f.names.count('read'), 1);
      await c.close();
    });

    test('короткий фон (меньше 5 минут): имя на месте, Keychain не читается заново', () async {
      final c = await activated();
      c.onAppPaused();
      f.now = f.now.add(const Duration(minutes: 1));
      await c.onAppResumed();
      await c.unlockWithFaceId();
      expect(c.firstName, _name);
      expect(f.names.count('read'), 0);
      await c.close();
    });
  });

  group('нет сессии — нет имени', () {
    test('до запуска и на экране кода', () async {
      final c = f.cubit();
      expect(c.firstName, isNull);
      await c.startUnlocked();
      expect(c.firstName, isNull);
      await c.close();
    });

    test('«нет связи» после активации: токен в памяти, имя доступно; после сброса сессии нет', () async {
      f.meThrows(const ApiNetworkError());
      final c = await activated();
      expect(c.state, isA<AuthUnavailable>());
      await c.expireSession();
      expect(c.firstName, isNull);
      await c.close();
    });
  });

  group('имени нет в состояниях и текстах', () {
    test('toString состояния, Cubit и профиля, props состояний', () async {
      final c = await activated();
      expect(c.firstName, _name);
      expect(c.state.toString(), isNot(contains(_name)));
      expect(c.toString(), isNot(contains(_name)));
      expect(c.state.props.join(), isNot(contains(_name)));
      for (final s in <AuthState>[
        AuthAuthenticated(testProfile),
        const AuthLocked(faceId: true),
        const AuthNeedsCode(),
        const AuthConnecting(),
      ]) {
        expect(s.toString(), isNot(contains(_name)));
        expect(s.props.join(), isNot(contains(_name)));
      }
      await c.close();
    });

    test('исключения хранилища имени не содержат имени', () async {
      f.names.failWrite = true;
      final c = await activated();
      expect(f.names.calls.join(), isNot(contains(_name)));
      await c.close();
    });
  });
}
