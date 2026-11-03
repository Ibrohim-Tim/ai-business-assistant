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

/// Токен в iOS Keychain: `unlocked_this_device` (только это устройство, только когда телефон разблокирован,
/// в резервные копии и на другие устройства не переносится), без синхронизации с iCloud Keychain.
///
/// Важно: `unlocked_this_device` не требует код-пароля на телефоне; чтобы Keychain отказывал без
/// код-пароля, нужен режим `passcode`. Требование «нет код-пароля — понятное сообщение» решается отдельно.
class SecureTokenStore implements TokenStore {
  SecureTokenStore({
    this._storage = const FlutterSecureStorage(iOptions: iosOptions),
  });

  static const IOSOptions iosOptions = IOSOptions(
    accessibility: KeychainAccessibility.unlocked_this_device,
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
