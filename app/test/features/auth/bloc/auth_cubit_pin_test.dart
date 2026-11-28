import 'dart:async';

import 'package:app/core/network/api_error.dart';
import 'package:app/core/storage/token_store.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/auth/domain/pin_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';

// Свой код входа (этап 8А): первый вход (код, повтор, Face ID), повторный вход (код и Face ID), пауза после пяти неверных вводов,
// стирание после десяти, «Забыли код?», старая установка без записи кода. Время идёт по часам фикстуры (`f.now`), реальных пауз нет.
// Коды выдуманные (`testPin`, `otherPin`, `wrongPin` из фикстуры).

const String _activationCode = 'ABCD-EFGH-JKLM';

void main() {
  setUpAll(() => registerFallbackValue(''));

  late AuthFixture f;
  final t0 = DateTime.utc(2026, 11, 3, 12);

  setUp(() {
    f = AuthFixture(stored: null, withPin: false);
    f.now = t0;
  });

  AuthCubit make() {
    final c = f.cubit();
    addTearDown(c.close);
    return c;
  }

  /// Состояния, которые прошёл Cubit с момента вызова.
  List<AuthState> record(AuthCubit c) {
    final states = <AuthState>[];
    final sub = c.stream.listen(states.add);
    addTearDown(sub.cancel);
    return states;
  }

  void biometricsPresent() =>
      when(() => f.biometrics.canUseFaceId()).thenAnswer((_) async => true);

  Future<AuthCubit> freshActivation({bool biometrics = false}) async {
    if (biometrics) biometricsPresent();
    final c = make();
    await c.start();
    expect(
      await c.activate(code: _activationCode, deviceLabel: 'iOS'),
      ActivationOutcome.success,
    );
    return c;
  }

  /// Код создан ранее: токен в Keychain и запись кода лежат на телефоне ([faceId] — флаг Face ID).
  void codeCreated({bool faceId = false}) {
    f = AuthFixture(withPin: true, faceId: faceId);
    f.now = t0;
  }

  group('первый вход: создание кода', () {
    test(
      'после активации — экран создания кода, профиль не грузится',
      () async {
        final c = await freshActivation();
        expect(c.state, const AuthCreatingPin());
        expect(c.token, newToken);
        verifyNever(() => f.api.me());
        expect(
          c.hasWelcome,
          isFalse,
          reason: 'приветствие после кода и Face ID',
        );
      },
    );

    test('прежние данные кода стираются до записи токена', () async {
      f = AuthFixture(stored: null, withPin: true);
      f.pins
        ..failures = 4
        ..pauseUntil = t0.add(const Duration(seconds: 9));
      var wipedAtWrite = -1;
      when(() => f.tokens.write(any())).thenAnswer((_) async {
        wipedAtWrite = f.pins.count('deleteAll');
      });
      final c = make();
      await c.start();
      await c.activate(code: _activationCode, deviceLabel: 'x');
      expect(wipedAtWrite, 1, reason: 'к моменту записи токена код уже стёрт');
      expect(f.pins.isEmpty, isTrue);
    });

    test(
      'прежний код не стёрся: токен не записывается, выдача отзывается',
      () async {
        f = AuthFixture(stored: null, withPin: true);
        f.pins.failDelete = true;
        final c = make();
        await c.start();
        expect(
          await c.activate(code: _activationCode, deviceLabel: 'x'),
          ActivationOutcome.storageFailed,
        );
        verifyNever(() => f.tokens.write(any()));
        verify(() => f.api.logout()).called(1);
        expect(c.token, isNull);
        expect(c.state, const AuthNeedsCode());
      },
    );

    test('слишком простой код не принимается и ничего не меняет', () async {
      final c = await freshActivation();
      final states = record(c);
      for (final pin in [
        '00000',
        '77777',
        '12345',
        '54321',
        '01234',
        '98765',
      ]) {
        expect(c.submitNewPin(pin), NewPinOutcome.tooSimple, reason: pin);
      }
      await Future<void>.delayed(Duration.zero);
      expect(states, isEmpty);
      expect(c.state, const AuthCreatingPin());
      expect(f.hasher.calls, isEmpty);
      expect(f.pins.record, isNull);
    });

    test('не пять цифр: ввод игнорируется', () async {
      final c = await freshActivation();
      for (final pin in ['', '1234', '482155', 'abcde']) {
        expect(c.submitNewPin(pin), NewPinOutcome.ignored, reason: pin);
      }
      expect(c.state, const AuthCreatingPin());
    });

    test(
      'подходящий код: экран повтора, код в состояние не попадает',
      () async {
        final c = await freshActivation();
        expect(c.submitNewPin(testPin), NewPinOutcome.accepted);
        expect(c.state, const AuthConfirmingPin());
        for (final text in [
          c.state.toString(),
          '${c.state.props}',
          '${const AuthCreatingPin().props}',
        ]) {
          expect(text, isNot(contains(testPin)));
        }
      },
    );

    test('ввод нового кода вне экрана создания игнорируется', () async {
      final c = make();
      await c.start();
      expect(c.submitNewPin(testPin), NewPinOutcome.ignored);
      expect(await c.confirmPin(testPin), ConfirmPinOutcome.ignored);
    });

    test(
      'не совпал: «Коды не совпали», возврат к вводу нового, первый ввод забыт',
      () async {
        final c = await freshActivation();
        c.submitNewPin(testPin);
        expect(await c.confirmPin(otherPin), ConfirmPinOutcome.mismatch);
        expect(c.state, const AuthCreatingPin(notice: PinNotice.mismatch));
        expect(f.pins.record, isNull);
        expect(f.hasher.calls, isEmpty);
        // старый первый ввод не живёт: повтор без нового ввода ничего не сохраняет
        expect(await c.confirmPin(testPin), ConfirmPinOutcome.ignored);
        // и всё начинается заново
        expect(c.submitNewPin(otherPin), NewPinOutcome.accepted);
        expect(await c.confirmPin(otherPin), ConfirmPinOutcome.saved);
      },
    );

    test('совпал: запись в Keychain, счётчик, пауза и Face ID сброшены, дальше «Обзор»', () async {
      final c = await freshActivation();
      final states = record(c);
      c.submitNewPin(testPin);
      expect(await c.confirmPin(testPin), ConfirmPinOutcome.saved);
      await Future<void>.delayed(Duration.zero);

      expect(f.pins.record, f.hasher.recordFor(testPin));
      expect(f.pins.failures, 0);
      expect(f.pins.pauseUntil, isNull);
      expect(f.pins.faceId, isFalse);
      expect(f.hasher.calls, ['create']);
      expect(states, const [
        AuthConfirmingPin(),
        AuthConnecting(),
        AuthAuthenticated(testProfile),
      ]);
      expect(c.hasWelcome, isTrue);
      expect(c.takeWelcome(), isNotNull);
    });

    test('запись кода идёт последней: оборванное сохранение не оставляет код с чужим счётчиком', () async {
      final c = await freshActivation();
      c.submitNewPin(testPin);
      await c.confirmPin(testPin);
      final calls = f.pins.calls.where((c) => c != 'deleteAll').toList();
      expect(calls, [
        'writeFailures:0',
        'writePause',
        'writeFaceId:off',
        'writeRecord',
      ], reason: 'счётчик, пауза и Face ID сброшены, запись кода последней');
    });

    test(
      'не записалось в Keychain: код не сохранён, повторить можно',
      () async {
        final c = await freshActivation();
        f.pins.failWriteRecord = true;
        c.submitNewPin(testPin);
        expect(await c.confirmPin(testPin), ConfirmPinOutcome.storageFailed);
        expect(c.state, const AuthConfirmingPin());
        expect(f.pins.record, isNull);
        verifyNever(() => f.api.me());

        f.pins.failWriteRecord = false;
        expect(await c.confirmPin(testPin), ConfirmPinOutcome.saved);
        expect(c.state, const AuthAuthenticated(testProfile));
      },
    );

    test('расчёт хеша не удался: код не сохранён, повторить можно', () async {
      final c = await freshActivation();
      f.hasher.failCreate = true;
      c.submitNewPin(testPin);
      expect(await c.confirmPin(testPin), ConfirmPinOutcome.storageFailed);
      expect(c.state, const AuthConfirmingPin());
      expect(f.pins.record, isNull);
      f.hasher.failCreate = false;
      expect(await c.confirmPin(testPin), ConfirmPinOutcome.saved);
    });

    test('второй повтор во время сохранения игнорируется', () async {
      final c = await freshActivation();
      c.submitNewPin(testPin);
      final first = c.confirmPin(testPin);
      expect(await c.confirmPin(testPin), ConfirmPinOutcome.ignored);
      expect(await first, ConfirmPinOutcome.saved);
      expect(f.hasher.calls, ['create']);
    });
  });

  group('первый вход: Face ID', () {
    test('нет биометрии: шаг пропущен, Face ID выключен', () async {
      final c = await freshActivation();
      final states = record(c);
      c.submitNewPin(testPin);
      await c.confirmPin(testPin);
      await Future<void>.delayed(Duration.zero);
      expect(states.whereType<AuthOfferingFaceId>(), isEmpty);
      verifyNever(
        () => f.biometrics.authenticate(reason: any(named: 'reason')),
      );
      expect(f.pins.faceId, isFalse);
    });

    test('проверка биометрии упала: шаг пропущен', () async {
      when(() => f.biometrics.canUseFaceId())
          .thenAnswer((_) async => throw Exception('x'));
      final c = await freshActivation();
      c.submitNewPin(testPin);
      await c.confirmPin(testPin);
      expect(c.state, const AuthAuthenticated(testProfile));
    });

    test(
      'есть биометрия: после кода — предложение, профиль ещё не грузится',
      () async {
        final c = await freshActivation(biometrics: true);
        c.submitNewPin(testPin);
        await c.confirmPin(testPin);
        expect(c.state, const AuthOfferingFaceId());
        verifyNever(() => f.api.me());
        verifyNever(
          () => f.biometrics.authenticate(reason: any(named: 'reason')),
        );
      },
    );

    test('«Включить»: сразу пробный запрос, при успехе флаг включён и «Обзор» с полным приветствием', () async {
      final c = await freshActivation(biometrics: true);
      c.submitNewPin(testPin);
      await c.confirmPin(testPin);
      final states = record(c);
      await c.enableFaceId();
      await Future<void>.delayed(Duration.zero);
      verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .called(1);
      expect(f.pins.faceId, isTrue);
      expect(states, const [
        AuthOfferingFaceId(busy: true),
        AuthConnecting(),
        AuthAuthenticated(testProfile),
      ]);
      expect(c.takeWelcome(), isNotNull);
    });

    for (final result in [UnlockResult.cancelled, UnlockResult.unavailable]) {
      test(
        '«Включить»: ${result.name} — флаг остаётся выключенным, предложение на месте',
        () async {
          final c = await freshActivation(biometrics: true);
          c.submitNewPin(testPin);
          await c.confirmPin(testPin);
          f.faceIdReturns([result, UnlockResult.success]);
          final states = record(c);
          await c.enableFaceId();
          await Future<void>.delayed(Duration.zero);
          expect(states, const [
            AuthOfferingFaceId(busy: true),
            AuthOfferingFaceId(failed: true),
          ]);
          expect(f.pins.faceId, isFalse);
          verifyNever(() => f.api.me());
          // ещё одна попытка проходит
          await c.enableFaceId();
          expect(f.pins.faceId, isTrue);
          expect(c.state, const AuthAuthenticated(testProfile));
        },
      );
    }

    test('запрос прошёл, но флаг не записался: считается неудачей', () async {
      final c = await freshActivation(biometrics: true);
      c.submitNewPin(testPin);
      await c.confirmPin(testPin);
      f.pins.failWriteFaceId = true;
      await c.enableFaceId();
      expect(c.state, const AuthOfferingFaceId(failed: true));
      expect(f.pins.faceId, isFalse);
    });

    test('повторное «Включить» во время запроса игнорируется', () async {
      final c = await freshActivation(biometrics: true);
      c.submitNewPin(testPin);
      await c.confirmPin(testPin);
      final gate = Completer<UnlockResult>();
      when(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .thenAnswer((_) => gate.future);
      final first = c.enableFaceId();
      await c.enableFaceId();
      await c.skipFaceId();
      verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .called(1);
      expect(c.state, const AuthOfferingFaceId(busy: true));
      gate.complete(UnlockResult.success);
      await first;
      expect(c.state, const AuthAuthenticated(testProfile));
    });

    test('«Не сейчас»: Face ID выключен, запроса нет, дальше «Обзор» с полным приветствием', () async {
      final c = await freshActivation(biometrics: true);
      c.submitNewPin(testPin);
      await c.confirmPin(testPin);
      await c.skipFaceId();
      verifyNever(
        () => f.biometrics.authenticate(reason: any(named: 'reason')),
      );
      expect(f.pins.faceId, isFalse);
      expect(c.state, const AuthAuthenticated(testProfile));
      expect(c.takeWelcome(), isNotNull);
    });

    test(
      'предложение и «Не сейчас» вне экрана предложения игнорируются',
      () async {
        final c = make();
        await c.start();
        await c.enableFaceId();
        await c.skipFaceId();
        verifyNever(
          () => f.biometrics.authenticate(reason: any(named: 'reason')),
        );
      },
    );
  });

  group('первый вход: возврат из фона до конца создания кода', () {
    for (final entry in <String, Future<AuthCubit> Function()>{
      'создание': () => freshActivation(),
      'повтор': () async {
        final c = await freshActivation();
        c.submitNewPin(testPin);
        return c;
      },
      'предложение Face ID': () async {
        final c = await freshActivation(biometrics: true);
        c.submitNewPin(testPin);
        await c.confirmPin(testPin);
        return c;
      },
    }.entries) {
      test('${entry.key}: блокировать нечем, состояние не меняется', () async {
        final c = await entry.value();
        final before = c.state;
        c.onAppPaused();
        f.now = f.now.add(const Duration(minutes: 30));
        c.onAppReturning();
        expect(c.state, before);
        await c.onAppResumed();
        expect(c.state, before);
        expect(c.token, newToken, reason: 'сессия не сброшена');
        verifyNever(
          () => f.biometrics.authenticate(reason: any(named: 'reason')),
        );
      });
    }
  });

  group('повторный вход: код', () {
    test('запуск с записью кода и без Face ID: экран кода, токена в памяти нет, запросов нет', () async {
      codeCreated();
      final c = make();
      final states = record(c);
      await c.start();
      await Future<void>.delayed(Duration.zero);
      expect(c.state, const AuthLocked());
      expect(c.token, isNull);
      expect(states, const [AuthLocked()]);
      verifyNever(
        () => f.biometrics.authenticate(reason: any(named: 'reason')),
      );
      verifyNever(() => f.api.me());
    });

    test(
      'верный код: профиль и короткое приветствие, счётчик обнулён',
      () async {
        codeCreated();
        f.pins.failures = 3;
        final c = make();
        await c.start();
        final states = record(c);
        expect(await c.submitPin(testPin), PinCheck.correct);
        await Future<void>.delayed(Duration.zero);
        expect(states, const [
          AuthConnecting(),
          AuthAuthenticated(testProfile),
        ]);
        expect(c.token, storedToken);
        expect(f.pins.failures, 0);
        expect(
          c.takeWelcome(),
          isNull,
          reason: 'после разблокировки приветствие это сам экран кода',
        );
      },
    );

    test('неверный код: остаёмся на экране кода, счётчик записан', () async {
      codeCreated();
      final c = make();
      await c.start();
      expect(await c.submitPin(wrongPin), PinCheck.wrong);
      expect(c.state, const AuthLocked(failures: 1));
      expect(f.pins.failures, 1);
      expect(c.token, isNull);
      verifyNever(() => f.api.me());
    });

    test(
      'счётчик записывается ДО проверки, а после верного кода обнуляется',
      () async {
        codeCreated();
        final c = make();
        await c.start();
        f.hasher.holdVerify = Completer<void>();
        final check = c.submitPin(testPin);
        await Future<void>.delayed(Duration.zero);
        expect(
          f.pins.failures,
          1,
          reason: 'попытка засчитана, пока код ещё проверяется',
        );
        expect(f.hasher.calls, ['verify']);
        f.hasher.holdVerify!.complete();
        expect(await check, PinCheck.correct);
        expect(f.pins.failures, 0);
        expect(
          f.pins.calls.indexOf('writeFailures:1'),
          lessThan(f.pins.calls.indexOf('writeFailures:0')),
        );
      },
    );

    test('расчёт хеша не удался: код не подтверждён, попытка засчитана, исключения наружу нет', () async {
      codeCreated();
      final c = make();
      await c.start();
      f.hasher.failVerify = true;
      expect(await c.submitPin(testPin), PinCheck.wrong);
      expect(c.state, const AuthLocked(failures: 1));
      expect(f.pins.failures, 1);
      expect(c.token, isNull);
    });

    test('счётчик не записался: код не проверяется', () async {
      codeCreated();
      final c = make();
      await c.start();
      f.pins.failWriteFailures = true;
      expect(await c.submitPin(testPin), PinCheck.storageError);
      expect(f.hasher.calls, isEmpty);
      expect(c.state, const AuthLocked());
      expect(c.token, isNull);
    });

    test('ввод во время проверки и ввод не пяти цифр игнорируются', () async {
      codeCreated();
      final c = make();
      await c.start();
      f.hasher.holdVerify = Completer<void>();
      final first = c.submitPin(testPin);
      expect(await c.submitPin(testPin), PinCheck.ignored);
      f.hasher.holdVerify!.complete();
      await first;
      expect(f.hasher.calls, ['verify']);

      codeCreated();
      final d = make();
      await d.start();
      expect(await d.submitPin('1234'), PinCheck.ignored);
      expect(await d.submitPin('abcde'), PinCheck.ignored);
      expect(f.pins.failures, 0);
    });

    test('ввод кода не на экране кода игнорируется', () async {
      final c = make();
      await c.start();
      expect(c.state, const AuthNeedsCode());
      expect(await c.submitPin(testPin), PinCheck.ignored);
    });

    test('до пятой ошибки паузы нет, пятая включает паузу 30 секунд', () async {
      codeCreated();
      final c = make();
      await c.start();
      for (var i = 1; i <= 4; i++) {
        expect(await c.submitPin(wrongPin), PinCheck.wrong);
        expect(c.state, AuthLocked(failures: i));
      }
      expect(await c.submitPin(wrongPin), PinCheck.wrong);
      final until = t0.add(const Duration(seconds: 30));
      expect(c.state, AuthLocked(failures: 5, pausedUntil: until));
      expect(f.pins.failures, 5);
      expect(f.pins.pauseUntil, until);
    });

    test(
      'на паузе ввод не принимается и не засчитывается, даже верный',
      () async {
        codeCreated();
        final c = make();
        await c.start();
        for (var i = 0; i < 5; i++) {
          await c.submitPin(wrongPin);
        }
        f.hasher.calls.clear();
        f.pins.calls.clear();
        f.now = t0.add(const Duration(seconds: 29, milliseconds: 999));
        expect(await c.submitPin(testPin), PinCheck.paused);
        expect(await c.submitPin(wrongPin), PinCheck.paused);
        expect(f.hasher.calls, isEmpty);
        expect(f.pins.calls, isEmpty);
        expect(f.pins.failures, 5);
      },
    );

    test('пауза кончилась ровно через 30 секунд: ввод принимается', () async {
      codeCreated();
      final c = make();
      await c.start();
      for (var i = 0; i < 5; i++) {
        await c.submitPin(wrongPin);
      }
      f.now = t0.add(const Duration(seconds: 30));
      c.pauseElapsed();
      expect(c.state, const AuthLocked(failures: 5));
      expect(await c.submitPin(testPin), PinCheck.correct);
      expect(f.pins.failures, 0);
    });

    test('pauseElapsed пока пауза идёт ничего не меняет', () async {
      codeCreated();
      final c = make();
      await c.start();
      for (var i = 0; i < 5; i++) {
        await c.submitPin(wrongPin);
      }
      final before = c.state;
      f.now = t0.add(const Duration(seconds: 10));
      c.pauseElapsed();
      expect(c.state, before);
    });

    test('после паузы шестая–девятая ошибки паузы не дают', () async {
      codeCreated();
      final c = make();
      await c.start();
      for (var i = 0; i < 5; i++) {
        await c.submitPin(wrongPin);
      }
      f.now = t0.add(const Duration(seconds: 31));
      c.pauseElapsed();
      for (var i = 6; i <= 9; i++) {
        expect(await c.submitPin(wrongPin), PinCheck.wrong);
        expect(c.state, AuthLocked(failures: i), reason: 'ошибка $i');
      }
      expect(f.pins.failures, 9);
    });

    test(
      'десятая неверная подряд: всё на телефоне стёрто, нужен код активации',
      () async {
        codeCreated(faceId: true);
        f.names.value = 'Алексей';
        f.faceIdReturns([UnlockResult.cancelled]);
        final c = make();
        await c.start();
        for (var i = 0; i < 5; i++) {
          await c.submitPin(wrongPin);
        }
        f.now = t0.add(const Duration(seconds: 31));
        c.pauseElapsed();
        for (var i = 6; i <= 9; i++) {
          await c.submitPin(wrongPin);
        }
        expect(f.pins.failures, 9);
        expect(await c.submitPin(wrongPin), PinCheck.wiped);
        expect(
          c.state,
          const AuthNeedsCode(notice: AuthNotice.pinAttemptsExhausted),
        );
        expect(f.pins.isEmpty, isTrue);
        expect(f.names.value, isNull);
        verify(() => f.tokens.delete()).called(1);
        expect(c.token, isNull);
      },
    );

    test('десятый ввод верный: вход, а не стирание', () async {
      codeCreated();
      f.pins.failures = 9;
      final c = make();
      await c.start();
      expect(c.state, const AuthLocked(failures: 9));
      expect(await c.submitPin(testPin), PinCheck.correct);
      expect(c.state, const AuthAuthenticated(testProfile));
      expect(f.pins.failures, 0);
    });

    test(
      'верный код обнуляет счётчик: следующие четыре ошибки паузы не дают',
      () async {
        codeCreated();
        final c = make();
        await c.start();
        for (var i = 0; i < 4; i++) {
          await c.submitPin(wrongPin);
        }
        await c.submitPin(testPin);
        expect(f.pins.failures, 0);
        // блокировка заново
        c.onAppPaused();
        f.now = t0.add(const Duration(minutes: 6));
        c.onAppReturning();
        for (var i = 1; i <= 4; i++) {
          await c.submitPin(wrongPin);
          expect(c.state, AuthLocked(failures: i));
        }
      },
    );

    test(
      'счётчик переживает перезапуск: новый Cubit продолжает с него',
      () async {
        codeCreated();
        final first = make();
        await first.start();
        for (var i = 0; i < 3; i++) {
          await first.submitPin(wrongPin);
        }
        await first.close();

        final second = make();
        await second.start();
        expect(second.state, const AuthLocked(failures: 3));
        await second.submitPin(wrongPin);
        expect(second.state, const AuthLocked(failures: 4));
        expect(f.pins.failures, 4);
      },
    );

    test('пауза переживает перезапуск: остаток считается по часам', () async {
      codeCreated();
      final first = make();
      await first.start();
      for (var i = 0; i < 5; i++) {
        await first.submitPin(wrongPin);
      }
      await first.close();

      f.now = t0.add(const Duration(seconds: 12));
      final second = make();
      await second.start();
      expect(
        second.state,
        AuthLocked(
          failures: 5,
          pausedUntil: t0.add(const Duration(seconds: 30)),
        ),
      );
      expect(await second.submitPin(testPin), PinCheck.paused);
      f.now = t0.add(const Duration(seconds: 31));
      second.pauseElapsed();
      expect(await second.submitPin(testPin), PinCheck.correct);
    });

    test(
      'часы телефона переведены назад: пауза не длиннее 30 секунд',
      () async {
        codeCreated();
        f.pins
          ..failures = 5
          ..pauseUntil = t0.add(const Duration(hours: 5));
        final c = make();
        await c.start();
        expect(
          c.state,
          AuthLocked(
            failures: 5,
            pausedUntil: t0.add(const Duration(seconds: 30)),
          ),
        );
      },
    );

    test('в хранилище уже десять неверных (стирание не дошло до конца): стирается при запуске', () async {
      codeCreated();
      f.pins.failures = 10;
      f.names.value = 'Алексей';
      final c = make();
      await c.start();
      expect(
        c.state,
        const AuthNeedsCode(notice: AuthNotice.pinAttemptsExhausted),
      );
      expect(f.pins.isEmpty, isTrue);
      expect(f.names.value, isNull);
      verifyNever(
        () => f.biometrics.authenticate(reason: any(named: 'reason')),
      );
    });

    test(
      'стереть токен не удалось: сообщение об этом, а не «стёрто»',
      () async {
        codeCreated();
        f.pins.failures = 9;
        when(() => f.tokens.delete()).thenAnswer(
          (_) async =>
              throw const TokenStoreException(TokenStoreOperation.delete),
        );
        final c = make();
        await c.start();
        expect(await c.submitPin(wrongPin), PinCheck.wiped);
        expect(
          c.state,
          const AuthNeedsCode(notice: AuthNotice.signedOutTokenNotWiped),
        );
        expect(
          f.pins.isEmpty,
          isFalse,
          reason: 'токен остался, поэтому код не стирают (8В)',
        );
      },
    );

    test(
      'экран кода без токена в памяти: время фиксируется по часам приложения',
      () async {
        codeCreated();
        final c = make();
        expect(c.now, t0);
        f.now = t0.add(const Duration(seconds: 7));
        expect(c.now, t0.add(const Duration(seconds: 7)));
      },
    );
  });

  group('повторный вход: Face ID', () {
    test('включён: Cubit сам Face ID не запускает (его запрашивает слой приветствия), по запросу «Обзор» без приветствия-накладки', () async {
      codeCreated(faceId: true);
      final c = make();
      final states = record(c);
      await c.start();
      verifyNever(
        () => f.biometrics.authenticate(reason: any(named: 'reason')),
      );
      await c.unlockWithFaceId();
      await Future<void>.delayed(Duration.zero);
      expect(states, const [
        AuthLocked(faceId: true),
        AuthLocked(busy: true, faceId: true),
        AuthConnecting(),
        AuthAuthenticated(testProfile),
      ]);
      expect(
        c.takeWelcome(),
        isNull,
        reason: 'после разблокировки приветствие это сам экран кода',
      );
    });

    test('кнопка «Face ID» запускает запрос заново, сколько бы раз он ни отменялся', () async {
      codeCreated(faceId: true);
      f.faceIdReturns([
        UnlockResult.cancelled,
        UnlockResult.cancelled,
        UnlockResult.success,
      ]);
      final c = make();
      await c.start();
      await c.unlockWithFaceId();
      expect(c.state, const AuthLocked(faceId: true));
      await c.unlockWithFaceId();
      expect(c.state, const AuthLocked(faceId: true));
      await c.unlockWithFaceId();
      expect(c.state, const AuthAuthenticated(testProfile));
      verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .called(3);
    });

    test('кнопка во время запроса второй запрос не запускает', () async {
      codeCreated(faceId: true);
      final gate = Completer<UnlockResult>();
      when(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .thenAnswer((_) => gate.future);
      final c = make();
      await c.start();
      final first = c.unlockWithFaceId();
      await c.unlockWithFaceId();
      verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .called(1);
      gate.complete(UnlockResult.cancelled);
      await first;
    });

    test('Face ID выключен: не запускается сам и по кнопке', () async {
      codeCreated();
      final c = make();
      await c.start();
      await c.unlockWithFaceId();
      verifyNever(
        () => f.biometrics.authenticate(reason: any(named: 'reason')),
      );
      expect(c.state, const AuthLocked());
    });

    test(
      'неудачи и отмены Face ID в счётчик неверных вводов не идут',
      () async {
        codeCreated(faceId: true);
        f.faceIdReturns([
          UnlockResult.cancelled,
          UnlockResult.unavailable,
          UnlockResult.cancelled,
          UnlockResult.cancelled,
          UnlockResult.cancelled,
          UnlockResult.cancelled,
          UnlockResult.cancelled,
          UnlockResult.cancelled,
          UnlockResult.cancelled,
          UnlockResult.cancelled,
          UnlockResult.cancelled,
        ]);
        final c = make();
        await c.start();
        for (var i = 0; i < 10; i++) {
          await c.unlockWithFaceId();
        }
        expect(f.pins.failures, 0);
        expect(
          f.pins.calls.where((c) => c.startsWith('writeFailures')),
          isEmpty,
        );
        expect(c.state, const AuthLocked(faceId: true));
      },
    );

    test('успех Face ID обнуляет счётчик и паузу', () async {
      codeCreated(faceId: true);
      f.pins
        ..failures = 7
        ..pauseUntil = t0.add(const Duration(seconds: 20));
      f.faceIdReturns([UnlockResult.success]);
      final c = make();
      await c.start();
      expect(
        c.state,
        AuthLocked(
          faceId: true,
          failures: 7,
          pausedUntil: t0.add(const Duration(seconds: 20)),
        ),
        reason: 'Face ID работает и на паузе',
      );
      await c.unlockWithFaceId();
      expect(c.state, const AuthAuthenticated(testProfile));
      expect(f.pins.failures, 0);
      expect(f.pins.pauseUntil, isNull);
    });

    test('токен пропал из Keychain после проверки Face ID: нужен код активации, остатки кода стёрты', () async {
      codeCreated(faceId: true);
      var reads = 0;
      when(() => f.tokens.read())
          .thenAnswer((_) async => reads++ == 0 ? storedToken : null);
      final c = make();
      await c.startUnlocked();
      expect(c.state, const AuthNeedsCode());
      expect(c.token, isNull);
      expect(
        f.pins.faceId,
        isFalse,
        reason: 'Face ID прежней сессии не остаётся',
      );
    });
  });

  group('данные кода в памяти после входа', () {
    test('Face ID включён при первом входе: первая же блокировка идёт через Face ID', () async {
      final c = await freshActivation(biometrics: true);
      c.submitNewPin(testPin);
      await c.confirmPin(testPin);
      await c.enableFaceId();
      expect(c.state, const AuthAuthenticated(testProfile));
      f.faceIdReturns([UnlockResult.cancelled]);
      c.onAppPaused();
      f.now = t0.add(const Duration(minutes: 6));
      c.onAppReturning();
      expect(c.state, const AuthLocked(faceId: true));
      await c.onAppResumed();
      // Cubit сам Face ID при блокировке не запускает (это делает слой приветствия): был только пробный запрос при включении
      verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .called(1);
    });

    test(
      'Face ID не включали: блокировка без Face ID и без его запроса',
      () async {
        final c = await freshActivation(biometrics: true);
        c.submitNewPin(testPin);
        await c.confirmPin(testPin);
        await c.skipFaceId();
        c.onAppPaused();
        f.now = t0.add(const Duration(minutes: 6));
        c.onAppReturning();
        expect(c.state, const AuthLocked());
        await c.onAppResumed();
        verifyNever(
          () => f.biometrics.authenticate(reason: any(named: 'reason')),
        );
      },
    );

    test('после успеха на паузе и после верного кода следующая блокировка без паузы и без счётчика', () async {
      codeCreated(faceId: true);
      f.pins
        ..failures = 7
        ..pauseUntil = t0.add(const Duration(seconds: 20));
      f.faceIdReturns([UnlockResult.success, UnlockResult.cancelled]);
      final c = make();
      await c.start();
      await c.unlockWithFaceId();
      expect(c.state, const AuthAuthenticated(testProfile));
      c.onAppPaused();
      f.now = t0.add(const Duration(minutes: 6));
      c.onAppReturning();
      expect(
        c.state,
        const AuthLocked(faceId: true),
        reason: 'ни паузы, ни счётчика прежнего экрана',
      );
    });

    test('пауза в памяти обнуляется: возврат до конца прежней паузы начинается без неё', () async {
      codeCreated(faceId: true);
      f.pins
        ..failures = 5
        ..pauseUntil = t0.add(const Duration(seconds: 20));
      f.faceIdReturns([UnlockResult.success, UnlockResult.cancelled]);
      final c = f.cubit(relockAfter: const Duration(seconds: 1));
      addTearDown(c.close);
      await c.start();
      await c.unlockWithFaceId();
      expect(c.state, const AuthAuthenticated(testProfile));
      c.onAppPaused();
      f.now = t0.add(const Duration(seconds: 3));
      c.onAppReturning();
      expect(
        c.state,
        const AuthLocked(faceId: true),
        reason: 'прежняя пауза (до 20 с) после успеха Face ID не возвращается',
      );
    });

    test('после верного кода следующая блокировка без счётчика', () async {
      codeCreated();
      f.pins.failures = 3;
      final c = make();
      await c.start();
      await c.submitPin(testPin);
      c.onAppPaused();
      f.now = t0.add(const Duration(minutes: 6));
      c.onAppReturning();
      expect(c.state, const AuthLocked());
    });
  });

  group('возврат из фона с кодом', () {
    test('дольше relockAfter: экран кода сразу (синхронно), Face ID запрашивает слой, а не Cubit', () async {
      codeCreated(faceId: true);
      f.faceIdReturns([UnlockResult.success, UnlockResult.cancelled]);
      final c = make();
      await c.startUnlocked();
      expect(c.state, const AuthAuthenticated(testProfile));
      c.onAppPaused();
      f.now = t0.add(const Duration(minutes: 5, seconds: 1));
      c.onAppReturning();
      expect(
        c.state,
        const AuthLocked(faceId: true),
        reason: 'решение принято на inactive',
      );
      expect(c.token, isNull);
      verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .called(1);
      await c.onAppResumed();
      verifyNever(
        () => f.biometrics.authenticate(reason: any(named: 'reason')),
      );
      expect(c.state, const AuthLocked(faceId: true));
      await c.unlockWithFaceId();
      verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .called(1);
    });

    test('без Face ID: экран кода, запросов нет', () async {
      codeCreated();
      final c = make();
      await c.start();
      await c.submitPin(testPin);
      c.onAppPaused();
      f.now = t0.add(const Duration(minutes: 6));
      c.onAppReturning();
      await c.onAppResumed();
      expect(c.state, const AuthLocked());
      verifyNever(
        () => f.biometrics.authenticate(reason: any(named: 'reason')),
      );
      expect(await c.submitPin(testPin), PinCheck.correct);
    });

    test(
      'блокировка не читает Keychain заново: запись кода в памяти',
      () async {
        codeCreated();
        final c = make();
        await c.start();
        await c.submitPin(testPin);
        final reads = f.pins.count('readRecord');
        c.onAppPaused();
        f.now = t0.add(const Duration(minutes: 6));
        c.onAppReturning();
        expect(f.pins.count('readRecord'), reads);
      },
    );

    test('ровно relockAfter не блокирует', () async {
      codeCreated();
      final c = make();
      await c.start();
      await c.submitPin(testPin);
      c.onAppPaused();
      f.now = t0.add(const Duration(minutes: 5));
      c.onAppReturning();
      expect(c.state, const AuthAuthenticated(testProfile));
    });
  });

  group('«Забыли код?»', () {
    test('стирает всё и ведёт на ввод кода активации без пояснения', () async {
      codeCreated(faceId: true);
      f.names.value = 'Алексей';
      f.pins.failures = 2;
      f.faceIdReturns([UnlockResult.cancelled]);
      final c = make();
      await c.start();
      await c.forgotPin();
      expect(c.state, const AuthNeedsCode());
      expect(f.pins.isEmpty, isTrue);
      expect(f.names.value, isNull);
      verify(() => f.tokens.delete()).called(1);
      expect(c.token, isNull);
    });

    test('вне экрана кода ничего не делает', () async {
      final c = make();
      await c.start();
      await c.forgotPin();
      verifyNever(() => f.tokens.delete());
    });

    test('токен не стёрся: пояснение об этом', () async {
      codeCreated();
      when(() => f.tokens.delete()).thenAnswer(
        (_) async =>
            throw const TokenStoreException(TokenStoreOperation.delete),
      );
      final c = make();
      await c.start();
      await c.forgotPin();
      expect(
        c.state,
        const AuthNeedsCode(notice: AuthNotice.signedOutTokenNotWiped),
      );
    });
  });

  group('отзыв токена на сервере при стирании (8В): best effort', () {
    // `POST /v1/auth/logout` отзывает токен из заголовка запроса. Токен берётся из Keychain до стирания и уходит только в этот запрос
    // (`AuthApi.revokeToken`), в память сессии не попадает.
    Future<AuthCubit> startLocked({int failures = 0}) async {
      f = AuthFixture(withPin: true, failures: failures);
      f.now = t0;
      final c = make();
      await c.start();
      expect(c.state, isA<AuthLocked>());
      return c;
    }

    test(
      '«Забыли код?»: токен отозван на сервере, на телефоне всё стёрто',
      () async {
        final c = await startLocked();
        await c.forgotPin();
        await c.revokeSettled;
        verify(() => f.api.revokeToken(storedToken)).called(1);
        expect(c.state, const AuthNeedsCode());
        expect(
          c.token,
          isNull,
          reason: 'токена в памяти сессии нет и во время отзыва',
        );
        expect(f.pins.isEmpty, isTrue);
        verify(() => f.tokens.delete()).called(1);
      },
    );

    test(
      'десятый неверный ввод: токен отозван на сервере, данные стёрты',
      () async {
        final c = await startLocked(failures: 9);
        expect(await c.submitPin(wrongPin), PinCheck.wiped);
        await c.revokeSettled;
        verify(() => f.api.revokeToken(storedToken)).called(1);
        expect(
          c.state,
          const AuthNeedsCode(notice: AuthNotice.pinAttemptsExhausted),
        );
        expect(f.pins.isEmpty, isTrue);
      },
    );

    test('запуск с уже записанным десятым вводом (приложение закрыли посреди стирания): стирание доводится и токен отзывается', () async {
      f = AuthFixture(withPin: true, failures: 10);
      f.now = t0;
      final c = make();
      await c.start();
      await c.revokeSettled;
      expect(
        c.state,
        const AuthNeedsCode(notice: AuthNotice.pinAttemptsExhausted),
      );
      verify(() => f.api.revokeToken(storedToken)).called(1);
    });

    for (final failure in <String, Object>{
      'нет сети': const ApiNetworkError(),
      'таймаут': const ApiTimeout(),
      '401 (токен уже недействителен)': const ApiUnauthorized(),
      '500': const ApiServerError(500),
      'непредвиденная ошибка': StateError('сбой'),
    }.entries) {
      test(
        '«Забыли код?»: отзыв упал (${failure.key}) — стирание всё равно выполнено, ошибки наружу нет',
        () async {
          final c = await startLocked();
          when(() => f.api.revokeToken(any()))
              .thenAnswer((_) async => throw failure.value);
          await c.forgotPin();
          await c.revokeSettled;
          expect(c.state, const AuthNeedsCode());
          expect(f.pins.isEmpty, isTrue);
          expect(f.names.value, isNull);
          verify(() => f.tokens.delete()).called(1);
          verify(() => f.api.revokeToken(storedToken)).called(1);
        },
      );

      test(
        'десятый неверный ввод: отзыв упал (${failure.key}) — данные стёрты, результат «wiped»',
        () async {
          final c = await startLocked(failures: 9);
          when(() => f.api.revokeToken(any()))
              .thenAnswer((_) async => throw failure.value);
          expect(await c.submitPin(wrongPin), PinCheck.wiped);
          await c.revokeSettled;
          expect(
            c.state,
            const AuthNeedsCode(notice: AuthNotice.pinAttemptsExhausted),
          );
          expect(f.pins.isEmpty, isTrue);
          verify(() => f.tokens.delete()).called(1);
        },
      );
    }

    test('отзыв не блокирует: «Забыли код?» завершается, пока ответа сервера нет, экран уже на вводе кода активации', () async {
      final c = await startLocked();
      final never = Completer<void>();
      when(() => f.api.revokeToken(any())).thenAnswer((_) => never.future);
      await c.forgotPin().timeout(const Duration(seconds: 1));
      expect(c.state, const AuthNeedsCode());
      expect(f.pins.isEmpty, isTrue);
      verify(() => f.api.revokeToken(storedToken)).called(1);
      never.complete();
      await c.revokeSettled;
    });

    test('новая активация во время отзыва не затрагивается: токен новой сессии остаётся', () async {
      final c = await startLocked();
      final pending = Completer<void>();
      when(() => f.api.revokeToken(any())).thenAnswer((_) => pending.future);
      await c.forgotPin();
      expect(
        await c.activate(code: _activationCode, deviceLabel: 'iOS'),
        ActivationOutcome.success,
      );
      pending.complete();
      await c.revokeSettled;
      expect(c.token, newToken);
      expect(c.state, const AuthCreatingPin());
    });

    test(
      'токен из Keychain прочитать не удалось: стирание идёт, отзыва нет',
      () async {
        final c = await startLocked();
        when(() => f.tokens.read()).thenAnswer(
          (_) async =>
              throw const TokenStoreException(TokenStoreOperation.read),
        );
        await c.forgotPin();
        await c.revokeSettled;
        expect(c.state, const AuthNeedsCode());
        expect(f.pins.isEmpty, isTrue);
        verifyNever(() => f.api.revokeToken(any()));
      },
    );

    test(
      'токен стереть не удалось: отзыв всё равно идёт, код входа остаётся',
      () async {
        final c = await startLocked();
        when(() => f.tokens.delete()).thenAnswer(
          (_) async =>
              throw const TokenStoreException(TokenStoreOperation.delete),
        );
        await c.forgotPin();
        await c.revokeSettled;
        expect(
          c.state,
          const AuthNeedsCode(notice: AuthNotice.signedOutTokenNotWiped),
        );
        verify(() => f.api.revokeToken(storedToken)).called(1);
        expect(
          f.pins.isEmpty,
          isFalse,
          reason: 'токен остался: код не стирают (8В)',
        );
      },
    );

    test('обычный выход и конец сессии (401) отзыв в фоне не используют (выход сам обращается к серверу, 401 — токен уже недействителен)', () async {
      f = AuthFixture(withPin: true);
      f.now = t0;
      final c = make();
      await c.startUnlocked();
      expect(c.state, const AuthAuthenticated(testProfile));
      await c.logout();
      verifyNever(() => f.api.revokeToken(any()));
      verify(() => f.api.logout()).called(1);
    });
  });

  group('запуск: что на телефоне, туда и ведёт (8В)', () {
    test(
      'токена нет → ввод кода активации, остатки кода входа стёрты',
      () async {
        f = AuthFixture(stored: null, withPin: true);
        f.now = t0;
        final c = make();
        await c.start();
        expect(c.state, const AuthNeedsCode());
        expect(c.token, isNull);
        verifyNever(() => f.api.me());
      },
    );

    test('токен есть, код есть → экран блокировки (AuthLocked), токена в памяти нет', () async {
      codeCreated();
      final c = make();
      await c.start();
      expect(c.state, const AuthLocked());
      expect(c.token, isNull);
      verifyNever(() => f.api.me());
    });

    test('токен есть, кода нет (закрыли посреди создания кода) → сразу создание кода, новый код активации не нужен', () async {
      f = AuthFixture(withPin: false);
      f.now = t0;
      final c = make();
      await c.start();
      expect(c.state, const AuthCreatingPin());
      expect(
        c.token,
        storedToken,
        reason: 'токен в памяти, как после активации',
      );
      verifyNever(() => f.tokens.delete());
      verifyNever(
        () => f.api.activate(
          code: any(named: 'code'),
          deviceLabel: any(named: 'deviceLabel'),
        ),
      );
      verifyNever(() => f.api.me());
      verifyNever(
        () => f.biometrics.authenticate(reason: any(named: 'reason')),
      );
      expect(f.pins.isEmpty, isTrue);
    });

    test('после возобновления код создаётся, повторяется и открывает «Обзор» с приветствием по имени из Keychain', () async {
      f = AuthFixture(withPin: false);
      f.now = t0;
      f.names.value = 'Алексей';
      final c = make();
      await c.start();
      expect(c.state, const AuthCreatingPin());
      expect(c.greetingName, 'Алексей');
      await completePinSetup(c);
      expect(c.state, const AuthAuthenticated(testProfile));
      expect(f.pins.record, isNotNull, reason: 'код записан');
      expect(c.hasWelcome, isTrue);
      expect(c.takeWelcome()?.firstName, 'Алексей');
      verifyNever(
        () => f.api.activate(
          code: any(named: 'code'),
          deviceLabel: any(named: 'deviceLabel'),
        ),
      );
    });

    test('возобновлённое создание кода: возврат из фона на 30 минут блокировки не даёт', () async {
      f = AuthFixture(withPin: false);
      f.now = t0;
      final c = make();
      await c.start();
      c.onAppPaused();
      f.now = t0.add(const Duration(minutes: 30));
      c.onAppReturning();
      await c.onAppResumed();
      expect(c.state, const AuthCreatingPin());
    });

    test(
      'остатки счётчика и Face ID без записи кода на создание кода не влияют',
      () async {
        f = AuthFixture(withPin: false);
        f.now = t0;
        f.pins
          ..failures = 9
          ..pauseUntil = t0.add(const Duration(seconds: 20))
          ..faceId = true;
        final c = make();
        await c.start();
        expect(c.state, const AuthCreatingPin());
      },
    );

    test(
      'испорченная запись кода считается отсутствующей: создание кода',
      () async {
        codeCreated();
        f.pins.record =
            null; // разбор испорченной строки даёт null: так видит хранилище
        final c = make();
        await c.start();
        expect(c.state, const AuthCreatingPin());
      },
    );

    test('токен прочитать не удалось: «нет доступа к хранилищу», создание кода не открывается', () async {
      f = AuthFixture(withPin: false);
      when(() => f.tokens.read()).thenAnswer(
        (_) async => throw const TokenStoreException(TokenStoreOperation.read),
      );
      final c = make();
      await c.start();
      expect(c.state, const AuthUnavailable(UnavailableReason.storage));
      expect(c.token, isNull);
    });

    test('код прочитать не удалось: «нет доступа к хранилищу», «Повторить» запускает заново', () async {
      codeCreated();
      f.pins.failRead = true;
      final c = make();
      await c.start();
      expect(c.state, const AuthUnavailable(UnavailableReason.storage));
      expect(c.token, isNull);
      verifyNever(() => f.tokens.delete());
      f.pins.failRead = false;
      await c.retry();
      expect(c.state, const AuthLocked());
    });

    test(
      'токена нет вовсе: код активации без пояснения, запись кода не читается',
      () async {
        final c = make();
        await c.start();
        expect(c.state, const AuthNeedsCode());
        expect(f.pins.count('readRecord'), 0);
      },
    );
  });

  group('все пути стирания очищают токен, имя и четыре записи кода', () {
    // Заполнено всё: токен в Keychain, имя, запись кода, счётчик, пауза и Face ID.
    void fillEverything() {
      f.names.value = 'Алексей';
      f.pins
        ..record = f.hasher.recordFor(testPin)
        ..failures = 3
        ..pauseUntil = t0.add(const Duration(seconds: 10))
        ..faceId = true;
    }

    void expectNothingLeft(AuthCubit c) {
      expect(f.names.value, isNull, reason: 'имя');
      expect(f.pins.record, isNull, reason: 'запись кода');
      expect(f.pins.failures, 0, reason: 'счётчик');
      expect(f.pins.pauseUntil, isNull, reason: 'пауза');
      expect(f.pins.faceId, isFalse, reason: 'Face ID');
      verify(() => f.tokens.delete()).called(greaterThanOrEqualTo(1));
      expect(c.token, isNull, reason: 'токен в памяти');
      expect(c.firstName, isNull);
    }

    final paths = <String, Future<AuthCubit> Function()>{
      'выход': () async {
        f = AuthFixture();
        f.now = t0;
        fillEverything();
        f.faceIdReturns([UnlockResult.success]);
        final c = make();
        await c.startUnlocked();
        expect(c.state, const AuthAuthenticated(testProfile));
        await c.logout();
        return c;
      },
      'конец сессии (401)': () async {
        f = AuthFixture();
        f.now = t0;
        fillEverything();
        final c = make();
        await c.startUnlocked();
        c.sessionExpired();
        await Future<void>.delayed(Duration.zero);
        return c;
      },
      'первый запуск после установки': () async {
        f = AuthFixture(firstRun: true);
        f.now = t0;
        fillEverything();
        final c = make();
        await c.start();
        return c;
      },
      'десять неверных вводов': () async {
        f = AuthFixture(withPin: true);
        f.now = t0;
        fillEverything();
        f.pins
          ..failures = 9
          ..pauseUntil = null
          ..faceId = false;
        final c = make();
        await c.start();
        await c.submitPin(wrongPin);
        return c;
      },
      '«Забыли код?»': () async {
        f = AuthFixture(withPin: true);
        f.now = t0;
        fillEverything();
        f.pins.faceId = false;
        final c = make();
        await c.start();
        await c.forgotPin();
        return c;
      },
    };

    for (final entry in paths.entries) {
      test(entry.key, () async {
        final c = await entry.value();
        expectNothingLeft(c);
      });
    }
  });

  group('код нигде не светится', () {
    test('состояния, props и запись кода не содержат ни код, ни хеш', () async {
      final c = await freshActivation(biometrics: true);
      final seen = <String>[];
      final sub = c.stream.listen((s) => seen.addAll(['$s', '${s.props}']));
      c.submitNewPin(testPin);
      await c.confirmPin(testPin);
      await c.skipFaceId();
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(seen, isNotEmpty);
      for (final text in seen) {
        expect(text, isNot(contains(testPin)));
      }
      final record = f.pins.record!;
      expect(record.toString(), isNot(contains(testPin)));
    });

    test('в Keychain лежит запись, а не сам код', () async {
      final c = await freshActivation();
      c.submitNewPin(testPin);
      await c.confirmPin(testPin);
      final stored = f.pins.record!.encode();
      expect(stored, isNot(contains(testPin)));
      expect(f.pins.calls.where((c) => c.contains(testPin)), isEmpty);
    });
  });

  test('пороги: пять — пауза, десять — стирание (границы спецификации)', () {
    expect(pinPauseAfterFailures, 5);
    expect(pinWipeAfterFailures, 10);
  });
}
