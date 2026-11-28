import 'package:shared_preferences/shared_preferences.dart';

import 'first_name_store.dart';
import 'pin_store.dart';
import 'session_wipe.dart';
import 'token_store.dart';

/// Признак «приложение уже запускалось после установки». Хранится в данных приложения (UserDefaults
/// на iOS), которые удаляются вместе с приложением, в отличие от Keychain.
abstract interface class InstallMarker {
  Future<bool> isSet();
  Future<void> set();
}

class PreferencesInstallMarker implements InstallMarker {
  static const String key = 'install_marker_v1';

  @override
  Future<bool> isSet() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(key) ?? false;
  }

  @override
  Future<void> set() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, true);
  }
}

/// Первый запуск после установки: токен из Keychain мог пережить удаление приложения, поэтому
/// его стирают, и только потом ставят признак. Если стереть не удалось, признак не ставится и
/// проверка повторится при следующем запуске. Возвращает true, если проверка выполнялась.
///
/// Имя собственника и своё хранилище кода ([pins]: запись кода, счётчик, пауза, признак Face ID) в Keychain пережили бы удаление
/// приложения так же, как токен, поэтому стираются там же (`wipeSessionData`). Сбой стирания имени или кода проверку не
/// останавливает и признак не задерживает: без токена они не показываются и не действуют (имя читается только после успешной
/// разблокировки или активации, код проверяется только при токене, а создание нового кода сбрасывает счётчик, паузу и признак).
/// Сбой стирания токена бросает [TokenStoreException], как и раньше.
Future<bool> clearTokenOnFirstRun({
  required TokenStore tokens,
  required FirstNameStore names,
  required PinStore pins,
  required InstallMarker marker,
}) async {
  if (await marker.isSet()) return false;
  final wiped = await wipeSessionData(tokens: tokens, names: names, pins: pins);
  if (!wiped.token) throw const TokenStoreException(TokenStoreOperation.delete);
  await marker.set();
  return true;
}
