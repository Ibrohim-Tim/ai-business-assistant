import 'package:flutter/services.dart' show PlatformException;
import 'package:local_auth/local_auth.dart';

/// Итог проверки Face ID.
enum UnlockResult {
  /// Face ID подтверждён.
  success,

  /// Отмена, неудачная попытка, временная блокировка: можно повторить или ввести код. Не ошибка.
  cancelled,

  /// На устройстве нет Face ID (не настроен или нет датчика): проверка невозможна.
  unavailable,

  /// «Слишком много попыток»: система заблокировала биометрию (временно или до ввода пароля телефона). Кнопку Face ID прячем до
  /// следующей успешной разблокировки (кодом), вход идёт по коду.
  lockedOut,
}

/// Face ID. Только биометрия, без запасного входа по код-паролю телефона: вход без Face ID идёт по своему коду приложения, а
/// пароль телефона в обход него (и его лимита попыток) пускать нельзя.
abstract interface class Biometrics {
  /// Есть ли на устройстве настроенная биометрия, которой можно проверить вход. Без неё шаг «включить Face ID» пропускается.
  Future<bool> canUseFaceId();

  /// Запрос биометрии (системный диалог). Первый запрос показывает системное разрешение на Face ID.
  Future<UnlockResult> authenticate({required String reason});
}

/// Соответствие кодов `local_auth` итогу разблокировки. Неизвестное — `cancelled` (остаёмся на блокировке).
UnlockResult unlockResultFor(LocalAuthExceptionCode code) => switch (code) {
  LocalAuthExceptionCode.noCredentialsSet ||
  LocalAuthExceptionCode.noBiometricsEnrolled ||
  LocalAuthExceptionCode.noBiometricHardware ||
  LocalAuthExceptionCode.uiUnavailable => UnlockResult.unavailable,
  LocalAuthExceptionCode.temporaryLockout ||
  LocalAuthExceptionCode.biometricLockout => UnlockResult.lockedOut,
  _ => UnlockResult.cancelled,
};

class LocalAuthBiometrics implements Biometrics {
  LocalAuthBiometrics([LocalAuthentication? auth])
    : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  @override
  Future<bool> canUseFaceId() async {
    try {
      if (!await _auth.isDeviceSupported()) return false;
      return (await _auth.getAvailableBiometrics()).isNotEmpty;
    } on LocalAuthException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<UnlockResult> authenticate({required String reason}) async {
    try {
      final ok = await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: true,
      );
      return ok ? UnlockResult.success : UnlockResult.cancelled;
    } on LocalAuthException catch (e) {
      return unlockResultFor(e.code);
    } on PlatformException {
      return UnlockResult.cancelled;
    }
  }
}
