import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../features/auth/domain/welcome.dart' show parseFirstName;
import 'token_store.dart' show SecureTokenStore;

/// Хранилище имени собственника для приветствия («Доброе утро, Алексей»). Имя приходит один раз в ответе активации и лежит на
/// телефоне рядом с токеном; на сервере его повторно не запрашивают.
abstract interface class FirstNameStore {
  /// Сохранённое имя (уже нормализованное `parseFirstName`); `null`, если его нет, оно пустое или испорчено.
  Future<String?> read();

  /// Сохраняет имя. Пустое имя (после нормализации) не сохраняется: `ArgumentError`.
  Future<void> write(String firstName);

  Future<void> delete();
}

enum FirstNameStoreOperation { read, write, delete }

/// Сбой хранилища имени. Текст платформенной ошибки и значение имени не сохраняются.
class FirstNameStoreException implements Exception {
  const FirstNameStoreException(this.operation);

  final FirstNameStoreOperation operation;

  @override
  String toString() => 'FirstNameStoreException(${operation.name})';
}

/// Имя в iOS Keychain в том же режиме, что токен ([SecureTokenStore.iosOptions]: `first_unlock_this_device`, только это устройство, без iCloud
/// Keychain), под своим ключом [storageKey]. Нормализуется тем же `parseFirstName` и при записи, и при чтении (старое или
/// испорченное значение не показывается как есть).
class SecureFirstNameStore implements FirstNameStore {
  SecureFirstNameStore({
    this._storage = const FlutterSecureStorage(
      iOptions: SecureTokenStore.iosOptions,
    ),
  });

  static const String storageKey = 'owner_first_name_v1';

  final FlutterSecureStorage _storage;

  @visibleForTesting
  FlutterSecureStorage get storage => _storage;

  @override
  Future<String?> read() async {
    try {
      return parseFirstName(await _storage.read(key: storageKey));
    } on PlatformException {
      throw const FirstNameStoreException(FirstNameStoreOperation.read);
    }
  }

  @override
  Future<void> write(String firstName) async {
    final normalized = parseFirstName(firstName);
    if (normalized == null) {
      // значение в сообщение не попадает
      throw ArgumentError('пустое имя не сохраняется');
    }
    try {
      await _storage.write(key: storageKey, value: normalized);
    } on PlatformException {
      throw const FirstNameStoreException(FirstNameStoreOperation.write);
    }
  }

  @override
  Future<void> delete() async {
    try {
      await _storage.delete(key: storageKey);
    } on PlatformException {
      throw const FirstNameStoreException(FirstNameStoreOperation.delete);
    }
  }
}
