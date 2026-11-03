import 'package:app/features/auth/data/biometrics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:mocktail/mocktail.dart';

class MockLocalAuth extends Mock implements LocalAuthentication {}

void main() {
  late MockLocalAuth auth;
  late LocalAuthBiometrics biometrics;

  setUp(() {
    auth = MockLocalAuth();
    biometrics = LocalAuthBiometrics(auth);
  });

  void stubAuthenticate(Future<bool> Function() answer) {
    when(
      () => auth.authenticate(
        localizedReason: any(named: 'localizedReason'),
        biometricOnly: false,
      ),
    ).thenAnswer((_) => answer());
  }

  test(
    'успех: Face ID или код-пароль подтверждены, biometricOnly выключен',
    () async {
      stubAuthenticate(() async => true);
      expect(
        await biometrics.authenticate(reason: 'Подтвердите'),
        UnlockResult.success,
      );
      verify(
        () => auth.authenticate(
          localizedReason: 'Подтвердите',
          biometricOnly: false,
        ),
      ).called(1);
    },
  );

  test('false (не подтвердили) — отмена, а не ошибка', () async {
    stubAuthenticate(() async => false);
    expect(await biometrics.authenticate(reason: 'x'), UnlockResult.cancelled);
  });

  group('коды LocalAuthException', () {
    final cancelled = [
      LocalAuthExceptionCode.userCanceled,
      LocalAuthExceptionCode.systemCanceled,
      LocalAuthExceptionCode.timeout,
      LocalAuthExceptionCode.authInProgress,
      LocalAuthExceptionCode.temporaryLockout,
      LocalAuthExceptionCode.biometricHardwareTemporarilyUnavailable,
    ];
    final unavailable = [
      LocalAuthExceptionCode.noCredentialsSet,
      LocalAuthExceptionCode.noBiometricsEnrolled,
      LocalAuthExceptionCode.noBiometricHardware,
      LocalAuthExceptionCode.uiUnavailable,
    ];

    for (final code in cancelled) {
      test('${code.name}: отмена, можно повторить', () async {
        stubAuthenticate(() async => throw LocalAuthException(code: code));
        expect(
          await biometrics.authenticate(reason: 'x'),
          UnlockResult.cancelled,
        );
        expect(unlockResultFor(code), UnlockResult.cancelled);
      });
    }

    for (final code in unavailable) {
      test('${code.name}: проверка недоступна', () async {
        stubAuthenticate(() async => throw LocalAuthException(code: code));
        expect(
          await biometrics.authenticate(reason: 'x'),
          UnlockResult.unavailable,
        );
        expect(unlockResultFor(code), UnlockResult.unavailable);
      });
    }

    test('все коды библиотеки разобраны: неизвестные считаются отменой', () {
      for (final code in LocalAuthExceptionCode.values) {
        final expected = unavailable.contains(code)
            ? UnlockResult.unavailable
            : UnlockResult.cancelled;
        expect(unlockResultFor(code), expected, reason: code.name);
      }
    });
  });

  test('PlatformException — отмена', () async {
    stubAuthenticate(() async => throw PlatformException(code: 'x'));
    expect(await biometrics.authenticate(reason: 'x'), UnlockResult.cancelled);
  });

  test('isDeviceSupported передаётся как есть', () async {
    when(() => auth.isDeviceSupported()).thenAnswer((_) async => false);
    expect(await biometrics.isDeviceSupported(), isFalse);
    when(() => auth.isDeviceSupported()).thenAnswer((_) async => true);
    expect(await biometrics.isDeviceSupported(), isTrue);
  });
}
