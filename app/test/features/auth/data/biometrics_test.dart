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
        biometricOnly: true,
      ),
    ).thenAnswer((_) => answer());
  }

  test('успех: Face ID подтверждён, biometricOnly включён (код-пароль телефона не пускает)', () async {
    stubAuthenticate(() async => true);
    expect(
      await biometrics.authenticate(reason: 'Подтвердите'),
      UnlockResult.success,
    );
    verify(
      () => auth.authenticate(
        localizedReason: 'Подтвердите',
        biometricOnly: true,
      ),
    ).called(1);
  });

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
      LocalAuthExceptionCode.biometricHardwareTemporarilyUnavailable,
    ];
    final lockedOut = [
      LocalAuthExceptionCode.temporaryLockout,
      LocalAuthExceptionCode.biometricLockout,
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

    for (final code in lockedOut) {
      test('${code.name}: «слишком много попыток»', () async {
        stubAuthenticate(() async => throw LocalAuthException(code: code));
        expect(
          await biometrics.authenticate(reason: 'x'),
          UnlockResult.lockedOut,
        );
        expect(unlockResultFor(code), UnlockResult.lockedOut);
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
            : lockedOut.contains(code)
            ? UnlockResult.lockedOut
            : UnlockResult.cancelled;
        expect(unlockResultFor(code), expected, reason: code.name);
      }
    });
  });

  test('PlatformException — отмена', () async {
    stubAuthenticate(() async => throw PlatformException(code: 'x'));
    expect(await biometrics.authenticate(reason: 'x'), UnlockResult.cancelled);
  });

  group('canUseFaceId', () {
    test('поддерживается и биометрия настроена: да', () async {
      when(() => auth.isDeviceSupported()).thenAnswer((_) async => true);
      when(() => auth.getAvailableBiometrics())
          .thenAnswer((_) async => [BiometricType.face]);
      expect(await biometrics.canUseFaceId(), isTrue);
    });

    test(
      'поддерживается, но биометрия не настроена (только пароль): нет',
      () async {
        when(() => auth.isDeviceSupported()).thenAnswer((_) async => true);
        when(() => auth.getAvailableBiometrics()).thenAnswer((_) async => []);
        expect(await biometrics.canUseFaceId(), isFalse);
      },
    );

    test('устройство не поддерживается: нет, без опроса биометрии', () async {
      when(() => auth.isDeviceSupported()).thenAnswer((_) async => false);
      expect(await biometrics.canUseFaceId(), isFalse);
      verifyNever(() => auth.getAvailableBiometrics());
    });

    test('сбой платформы: нет, а не ошибка', () async {
      when(() => auth.isDeviceSupported()).thenAnswer((_) async => true);
      when(() => auth.getAvailableBiometrics())
          .thenThrow(PlatformException(code: 'x'));
      expect(await biometrics.canUseFaceId(), isFalse);
      when(() => auth.getAvailableBiometrics()).thenThrow(
        const LocalAuthException(code: LocalAuthExceptionCode.uiUnavailable),
      );
      expect(await biometrics.canUseFaceId(), isFalse);
    });
  });
}
