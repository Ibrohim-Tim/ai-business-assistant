import 'package:flutter/services.dart' show PlatformException;
import 'package:local_auth/local_auth.dart';

/// Итог локальной разблокировки.
enum UnlockResult {
  /// Face ID или код-пароль устройства подтверждены.
  success,

  /// Отмена, неудачная попытка, временная блокировка: токен остаётся, можно повторить. Не ошибка.
  cancelled,

  /// На устройстве нет ни Face ID, ни код-пароля, проверка невозможна.
  unavailable,
}

/// Локальная защита экрана (Face ID с запасным вариантом — код-пароль устройства). Сервер её не проверяет.
abstract interface class Biometrics {
  /// Есть ли на устройстве код-пароль или биометрия: без них токен в Keychain не сохранить.
  Future<bool> isDeviceSupported();

  Future<UnlockResult> authenticate({required String reason});
}

/// Соответствие кодов `local_auth` итогу разблокировки. Неизвестное — `cancelled` (остаёмся на блокировке).
UnlockResult unlockResultFor(LocalAuthExceptionCode code) => switch (code) {
  LocalAuthExceptionCode.noCredentialsSet ||
  LocalAuthExceptionCode.noBiometricsEnrolled ||
  LocalAuthExceptionCode.noBiometricHardware ||
  LocalAuthExceptionCode.uiUnavailable => UnlockResult.unavailable,
  _ => UnlockResult.cancelled,
};

class LocalAuthBiometrics implements Biometrics {
  LocalAuthBiometrics([LocalAuthentication? auth])
    : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  @override
  Future<bool> isDeviceSupported() => _auth.isDeviceSupported();

  @override
  Future<UnlockResult> authenticate({required String reason}) async {
    try {
      final ok = await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: false,
      );
      return ok ? UnlockResult.success : UnlockResult.cancelled;
    } on LocalAuthException catch (e) {
      return unlockResultFor(e.code);
    } on PlatformException {
      return UnlockResult.cancelled;
    }
  }
}
