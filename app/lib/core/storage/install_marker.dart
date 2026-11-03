import 'package:shared_preferences/shared_preferences.dart';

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
Future<bool> clearTokenOnFirstRun({
  required TokenStore tokens,
  required InstallMarker marker,
}) async {
  if (await marker.isSet()) return false;
  await tokens.delete();
  await marker.set();
  return true;
}
