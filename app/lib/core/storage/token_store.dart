import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Хранилище токена устройства.
abstract interface class TokenStore {
  Future<String?> read();
  Future<void> write(String token);
  Future<void> delete();
}

enum TokenStoreOperation { read, write, delete }

/// Сбой хранилища. Текст платформенной ошибки не сохраняется.
class TokenStoreException implements Exception {
  const TokenStoreException(this.operation);

  final TokenStoreOperation operation;

  @override
  String toString() => 'TokenStoreException(${operation.name})';
}

/// Токен в iOS Keychain: режим `first_unlock_this_device` (`AfterFirstUnlockThisDeviceOnly`): только на этом устройстве, доступен
/// после первой разблокировки телефона после перезагрузки, в резервные копии и на другие устройства не переносится; без
/// синхронизации с iCloud Keychain. Код-пароль телефона не требуется (с 8А вход защищён своим кодом, `SecurePinStore`).
/// Прежний режим `passcode` (`WhenPasscodeSetThisDeviceOnly`) заменён: плагин читает и стирает записи по всем режимам, а токен
/// старой установки без записи кода при запуске стирается (`AuthCubit.start`).
///
/// Режим, в котором плагин на самом телефоне читает и стирает запись, прежней записанной в другом режиме, на симуляторе и
/// телефоне не проверялся: в исходниках плагина `read` и `delete` перебирают все режимы, `write` при смене режима стирает старую
/// запись и добавляет новую.
class SecureTokenStore implements TokenStore {
  SecureTokenStore({
    this._storage = const FlutterSecureStorage(iOptions: iosOptions),
  });

  static const IOSOptions iosOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
    synchronizable: false,
  );

  static const String storageKey = 'auth_token_v1';

  final FlutterSecureStorage _storage;

  @visibleForTesting
  FlutterSecureStorage get storage => _storage;

  @override
  Future<String?> read() async {
    try {
      final value = await _storage.read(key: storageKey);
      return (value == null || value.isEmpty) ? null : value;
    } on PlatformException {
      throw const TokenStoreException(TokenStoreOperation.read);
    }
  }

  @override
  Future<void> write(String token) async {
    if (token.isEmpty) {
      throw ArgumentError.value(token, 'token', 'пустой токен не сохраняется');
    }
    try {
      await _storage.write(key: storageKey, value: token);
    } on PlatformException {
      throw const TokenStoreException(TokenStoreOperation.write);
    }
  }

  @override
  Future<void> delete() async {
    try {
      await _storage.delete(key: storageKey);
    } on PlatformException {
      throw const TokenStoreException(TokenStoreOperation.delete);
    }
  }
}
