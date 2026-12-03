import 'dart:async';

import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/auth/domain/auto_lock.dart';
import 'package:app/features/auth/domain/pin_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';

// Настройки безопасности при разблокированном приложении (этап S2): автоблокировка, Face ID, смена кода. Коды выдуманные
// (`testPin`, `otherPin`, `wrongPin`), время идёт по часам фикстуры.

void main() {
  setUpAll(() => registerFallbackValue(''));

  late AuthFixture f;
  final t0 = DateTime.utc(2026, 12, 3, 12);

  setUp(() {
    f = AuthFixture(faceId: false);
    f.now = t0;
  });

  AuthCubit make({Duration? relockAfter}) {
    final c = f.cubit(relockAfter: relockAfter);
    addTearDown(c.close);
    return c;
  }

  Future<AuthCubit> authenticated({Duration? relockAfter}) async {
    final c = make(relockAfter: relockAfter);
    await c.start();
    expect(await c.submitPin(testPin), PinCheck.correct);
    expect(c.state, isA<AuthAuthenticated>());
    return c;
  }

  group('автоблокировка', () {
    test(
      'значение читается из Keychain при запуске, по умолчанию 5 минут',
      () async {
        final c = await authenticated();
        expect(c.autoLock, AutoLock.fiveMinutes);
        final other = AuthFixture(faceId: false);
        other.pins.autoLock = AutoLock.fifteenMinutes;
        final c2 = other.cubit();
        addTearDown(c2.close);
        await c2.start();
        expect(c2.autoLock, AutoLock.fifteenMinutes);
      },
    );

    for (final v in AutoLock.values) {
      test(
        '${v.code}: блокирует строго после срока, на сроке ещё нет',
        () async {
          f.pins.autoLock = v;
          final c = await authenticated();
          c.onAppPaused();
          f.now = t0.add(v.after);
          c.onAppReturning();
          if (v == AutoLock.immediately) {
            expect(
              c.state,
              isA<AuthLocked>(),
              reason: 'сразу: любой уход блокирует',
            );
            return;
          }
          expect(
            c.state,
            isA<AuthAuthenticated>(),
            reason: 'ровно срок не блокирует',
          );
          c.onAppPaused();
          f.now = f.now.add(v.after + const Duration(seconds: 1));
          c.onAppReturning();
          expect(c.state, isA<AuthLocked>());
        },
      );
    }

    test(
      '«сразу»: блокирует и на onAppResumed, если решения на возврате не было',
      () async {
        f.pins.autoLock = AutoLock.immediately;
        final c = await authenticated();
        c.onAppPaused();
        await c.onAppResumed();
        expect(c.state, isA<AuthLocked>());
      },
    );

    test('без ухода в фон (только inactive: системное окно) не блокирует ни при каком значении', () async {
      f.pins.autoLock = AutoLock.immediately;
      final c = await authenticated();
      c.onAppReturning();
      await c.onAppResumed();
      expect(c.state, isA<AuthAuthenticated>());
    });

    test(
      'setAutoLock пишет в Keychain, потом меняет значение; действует сразу',
      () async {
        final c = await authenticated();
        expect(await c.setAutoLock(AutoLock.oneMinute), isTrue);
        expect(f.pins.autoLock, AutoLock.oneMinute);
        expect(c.autoLock, AutoLock.oneMinute);
        c.onAppPaused();
        f.now = t0.add(const Duration(minutes: 1, seconds: 1));
        c.onAppReturning();
        expect(c.state, isA<AuthLocked>());
      },
    );

    test(
      'не записалось: прежнее значение остаётся и в памяти, и в Keychain',
      () async {
        final c = await authenticated();
        f.pins.failWriteAutoLock = true;
        expect(await c.setAutoLock(AutoLock.immediately), isFalse);
        expect(c.autoLock, AutoLock.fiveMinutes);
        expect(f.pins.autoLock, AutoLock.fiveMinutes);
      },
    );

    test(
      'то же значение ничего не пишет; на экране блокировки менять нельзя',
      () async {
        final c = await authenticated();
        expect(await c.setAutoLock(AutoLock.fiveMinutes), isTrue);
        expect(f.pins.count('writeAutoLock:5m'), 0);
        c.onAppPaused();
        f.now = t0.add(const Duration(minutes: 6));
        c.onAppReturning();
        expect(c.state, isA<AuthLocked>());
        expect(await c.setAutoLock(AutoLock.immediately), isFalse);
        expect(f.pins.autoLock, AutoLock.fiveMinutes);
      },
    );

    test('после стирания данных входа значение снова 5 минут (и в памяти, и в Keychain)', () async {
      f.pins.autoLock = AutoLock.fifteenMinutes;
      final c = make();
      await c.start();
      await c.forgotPin();
      expect(c.state, const AuthNeedsCode());
      expect(c.autoLock, AutoLock.fiveMinutes);
      expect(f.pins.autoLock, AutoLock.fiveMinutes);
    });
  });

  group('Face ID в настройках', () {
    void biometricsPresent([bool present = true]) =>
        when(() => f.biometrics.canUseFaceId())
            .thenAnswer((_) async => present);

    test('включение: проверка Face ID сейчас, потом запись признака', () async {
      biometricsPresent();
      final c = await authenticated();
      expect(c.faceIdEnabled, isFalse);
      expect(await c.setFaceId(true), FaceIdToggle.changed);
      expect(c.faceIdEnabled, isTrue);
      expect(f.pins.faceId, isTrue);
      verify(
        () => f.biometrics.authenticate(reason: 'Включить вход по Face ID'),
      ).called(1);
    });

    test('проверка не прошла или отменена: остаётся выключенным, признак не пишется', () async {
      biometricsPresent();
      f.faceIdReturns([UnlockResult.cancelled]);
      final c = await authenticated();
      expect(await c.setFaceId(true), FaceIdToggle.notConfirmed);
      expect(c.faceIdEnabled, isFalse);
      expect(f.pins.faceId, isFalse);
      expect(f.pins.count('writeFaceId:on'), 0);
    });

    test(
      'нет Face ID в телефоне: «недоступно», окно проверки не открывается',
      () async {
        biometricsPresent(false);
        final c = await authenticated();
        expect(await c.setFaceId(true), FaceIdToggle.unavailable);
        verifyNever(
          () => f.biometrics.authenticate(reason: any(named: 'reason')),
        );
        expect(await c.faceIdAvailable(), isFalse);
      },
    );

    test('система сообщила «нет биометрии» при проверке: недоступно', () async {
      biometricsPresent();
      f.faceIdReturns([UnlockResult.unavailable]);
      final c = await authenticated();
      expect(await c.setFaceId(true), FaceIdToggle.unavailable);
      expect(c.faceIdEnabled, isFalse);
    });

    test('признак не записался: значение прежнее', () async {
      biometricsPresent();
      final c = await authenticated();
      f.pins.failWriteFaceId = true;
      expect(await c.setFaceId(true), FaceIdToggle.storageFailed);
      expect(c.faceIdEnabled, isFalse);
    });

    test(
      'выключение без проверки; не записалось — остаётся включённым',
      () async {
        f = AuthFixture(faceId: true)..now = t0;
        f.pins.faceId = true;
        final c = await authenticated();
        expect(c.faceIdEnabled, isTrue);
        f.pins.failWriteFaceId = true;
        expect(await c.setFaceId(false), FaceIdToggle.storageFailed);
        expect(c.faceIdEnabled, isTrue);
        f.pins.failWriteFaceId = false;
        expect(await c.setFaceId(false), FaceIdToggle.changed);
        expect(c.faceIdEnabled, isFalse);
        expect(f.pins.faceId, isFalse);
        verifyNever(
          () => f.biometrics.authenticate(reason: any(named: 'reason')),
        );
      },
    );

    test('включённый Face ID показывается на экране блокировки после включения в настройках', () async {
      biometricsPresent();
      final c = await authenticated();
      await c.setFaceId(true);
      c.onAppPaused();
      f.now = t0.add(const Duration(minutes: 6));
      c.onAppReturning();
      expect(c.state, const AuthLocked(faceId: true));
    });

    test('на экране блокировки переключать нельзя', () async {
      biometricsPresent();
      final c = make();
      await c.start();
      expect(await c.setFaceId(true), FaceIdToggle.ignored);
      expect(f.pins.faceId, isFalse);
    });
  });

  group('смена кода', () {
    test('без подтверждения текущего кода сохранить нельзя', () async {
      final c = await authenticated();
      expect(await c.saveChangedPin(otherPin), ChangePinOutcome.ignored);
      expect(f.pins.count('writeRecord'), 0);
      expect(f.hasher.calls, isNot(contains('create')));
    });

    test('верный текущий код разрешает одно сохранение; Face ID, автоблокировка и токен не меняются', () async {
      f = AuthFixture(faceId: true)..now = t0;
      f.pins.autoLock = AutoLock.fifteenMinutes;
      final c = await authenticated();
      f.pins.calls.clear();
      expect(await c.checkCurrentPin(testPin), PinCheck.correct);
      expect(await c.saveChangedPin(otherPin), ChangePinOutcome.saved);
      expect(f.pins.faceId, isTrue, reason: 'Face ID остался');
      expect(f.pins.autoLock, AutoLock.fifteenMinutes);
      expect(
        f.pins.calls.where((x) => x.startsWith('writeFaceId')),
        isEmpty,
        reason: 'признак Face ID не трогали',
      );
      expect(f.pins.calls.where((x) => x.startsWith('writeAutoLock')), isEmpty);
      expect(c.token, storedToken);
      expect(c.state, isA<AuthAuthenticated>());
      expect(
        await c.saveChangedPin(wrongPin),
        ChangePinOutcome.ignored,
        reason: 'подтверждение действует на одно сохранение',
      );
    });

    test(
      'после смены входит только новый код, старый не принимается',
      () async {
        final c = await authenticated();
        await c.checkCurrentPin(testPin);
        await c.saveChangedPin(otherPin);
        c.onAppPaused();
        f.now = t0.add(const Duration(minutes: 6));
        c.onAppReturning();
        expect(await c.submitPin(testPin), PinCheck.wrong);
        expect(await c.submitPin(otherPin), PinCheck.correct);
      },
    );

    test('простой новый код не принимается, прежний остаётся', () async {
      final c = await authenticated();
      await c.checkCurrentPin(testPin);
      for (final pin in ['00000', '12345', '54321', '77777']) {
        expect(
          await c.saveChangedPin(pin),
          ChangePinOutcome.tooSimple,
          reason: pin,
        );
      }
      expect(f.pins.count('writeRecord'), 0);
      expect(await c.saveChangedPin(otherPin), ChangePinOutcome.saved);
    });

    test('неверный формат нового кода игнорируется', () async {
      final c = await authenticated();
      await c.checkCurrentPin(testPin);
      for (final pin in ['', '1234', '482159', '48a15']) {
        expect(
          await c.saveChangedPin(pin),
          ChangePinOutcome.ignored,
          reason: pin,
        );
      }
    });

    test('запись не удалась: прежний код действует, подтверждение сохраняется для повтора', () async {
      final c = await authenticated();
      await c.checkCurrentPin(testPin);
      f.pins.failWriteRecord = true;
      expect(await c.saveChangedPin(otherPin), ChangePinOutcome.storageFailed);
      expect(f.pins.record, f.hasher.recordFor(testPin));
      f.pins.failWriteRecord = false;
      expect(await c.saveChangedPin(otherPin), ChangePinOutcome.saved);
      expect(f.pins.record, f.hasher.recordFor(otherPin));
    });

    test('расчёт хеша не удался: код не меняется', () async {
      final c = await authenticated();
      await c.checkCurrentPin(testPin);
      f.hasher.failCreate = true;
      expect(await c.saveChangedPin(otherPin), ChangePinOutcome.storageFailed);
      expect(f.pins.record, f.hasher.recordFor(testPin));
    });

    test('закрытие экрана отменяет подтверждение', () async {
      final c = await authenticated();
      await c.checkCurrentPin(testPin);
      c.cancelPinChange();
      expect(await c.saveChangedPin(otherPin), ChangePinOutcome.ignored);
    });

    test('блокировка между шагами отменяет подтверждение', () async {
      final c = await authenticated();
      await c.checkCurrentPin(testPin);
      c.onAppPaused();
      f.now = t0.add(const Duration(minutes: 6));
      c.onAppReturning();
      expect(await c.submitPin(testPin), PinCheck.correct);
      expect(await c.saveChangedPin(otherPin), ChangePinOutcome.ignored);
    });

    test('неверный текущий код: счётчик пишется ДО проверки и общий с экраном блокировки', () async {
      final c = await authenticated();
      f.pins.calls.clear();
      f.hasher.holdVerify = Completer<void>();
      final check = c.checkCurrentPin(wrongPin);
      await Future<void>.delayed(Duration.zero);
      expect(f.pins.failures, 1, reason: 'попытка записана, проверка ещё идёт');
      expect(c.pinFailures, 1);
      f.hasher.holdVerify!.complete();
      expect(await check, PinCheck.wrong);
      expect(c.state, isA<AuthAuthenticated>());
      // тот же счётчик на экране блокировки
      c.onAppPaused();
      f.now = t0.add(const Duration(minutes: 6));
      c.onAppReturning();
      expect(c.state, const AuthLocked(failures: 1));
    });

    test('Keychain не принял счётчик: код не проверяется', () async {
      final c = await authenticated();
      f.pins.failWriteFailures = true;
      f.hasher.calls.clear();
      expect(await c.checkCurrentPin(testPin), PinCheck.storageError);
      expect(f.hasher.calls, isNot(contains('verify')));
      expect(await c.saveChangedPin(otherPin), ChangePinOutcome.ignored);
    });

    test('пятый неверный ввод включает паузу, во время неё ввод не принимается и не засчитывается', () async {
      final c = await authenticated();
      for (var i = 1; i < pinPauseAfterFailures; i++) {
        expect(await c.checkCurrentPin(wrongPin), PinCheck.wrong);
        expect(c.pinPausedUntil, isNull);
      }
      expect(await c.checkCurrentPin(wrongPin), PinCheck.wrong);
      expect(c.pinPausedUntil, t0.add(pinPauseDuration));
      expect(f.pins.pauseUntil, t0.add(pinPauseDuration));
      final before = f.pins.failures;
      expect(await c.checkCurrentPin(testPin), PinCheck.paused);
      expect(f.pins.failures, before);
      f.now = t0.add(pinPauseDuration + const Duration(seconds: 1));
      expect(c.pinPausedUntil, isNull);
      expect(await c.checkCurrentPin(testPin), PinCheck.correct);
      expect(f.pins.failures, 0);
    });

    test(
      'десятый неверный ввод стирает данные входа и ведёт на код активации',
      () async {
        final c = await authenticated();
        var result = PinCheck.wrong;
        for (var i = 1; i <= pinWipeAfterFailures; i++) {
          if (i == pinPauseAfterFailures + 1) {
            f.now = f.now.add(pinPauseDuration + const Duration(seconds: 1));
          }
          result = await c.checkCurrentPin(wrongPin);
        }
        expect(result, PinCheck.wiped);
        expect(c.state, isA<AuthNeedsCode>());
        expect(
          (c.state as AuthNeedsCode).notice,
          AuthNotice.pinAttemptsExhausted,
        );
        expect(f.pins.isEmpty, isTrue);
        expect(c.token, isNull);
        verify(() => f.tokens.delete()).called(greaterThanOrEqualTo(1));
      },
    );

    test('верный код обнуляет счётчик', () async {
      final c = await authenticated();
      await c.checkCurrentPin(wrongPin);
      await c.checkCurrentPin(wrongPin);
      expect(f.pins.failures, 2);
      expect(await c.checkCurrentPin(testPin), PinCheck.correct);
      expect(f.pins.failures, 0);
      expect(c.pinFailures, 0);
    });

    test(
      'на экране блокировки и вне сессии подтверждать текущий код нельзя',
      () async {
        final c = make();
        await c.start();
        expect(c.state, isA<AuthLocked>());
        expect(await c.checkCurrentPin(testPin), PinCheck.ignored);
        expect(f.pins.failures, 0, reason: 'попытка не засчитана');
      },
    );

    test('новый код не попадает ни в состояние, ни в toString', () async {
      final c = await authenticated();
      await c.checkCurrentPin(testPin);
      await c.saveChangedPin(otherPin);
      expect(c.state.toString(), isNot(contains(otherPin)));
      expect(c.state.props.join(), isNot(contains(otherPin)));
      expect(c.toString(), isNot(contains(otherPin)));
    });
  });
}
