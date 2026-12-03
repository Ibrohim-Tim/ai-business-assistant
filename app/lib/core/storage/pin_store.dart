import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../features/auth/domain/auto_lock.dart';
import '../../features/auth/domain/pin_hasher.dart';
import 'token_store.dart' show SecureTokenStore;

/// Хранилище своего кода входа: запись кода (соль, итерации, результат PBKDF2), счётчик неверных вводов подряд, время окончания
/// паузы и признак «Face ID включён». Всё лежит на этом телефоне и стирается вместе с токеном и именем. Сам код не хранится.
abstract interface class PinStore {
  /// Запись кода; `null`, если её нет или она испорчена.
  Future<PinRecord?> readRecord();
  Future<void> writeRecord(PinRecord record);

  /// Неверных вводов подряд; 0, если не записано или записано не число.
  Future<int> readFailures();
  Future<void> writeFailures(int failures);

  /// Когда кончается пауза (по часам телефона); `null` — паузы нет.
  Future<DateTime?> readPauseUntil();
  Future<void> writePauseUntil(DateTime? until);

  /// Face ID включён.
  Future<bool> readFaceId();
  Future<void> writeFaceId(bool enabled);

  /// Автоблокировка; не записана или нечитаемое значение — [AutoLock.byDefault].
  Future<AutoLock> readAutoLock();
  Future<void> writeAutoLock(AutoLock value);

  /// Стирает всё перечисленное. Пытается стереть каждый элемент, даже если предыдущий не стёрся; при любом сбое бросает
  /// [PinStoreException] в конце.
  Future<void> deleteAll();
}

enum PinStoreOperation { read, write, delete }

/// Сбой хранилища кода. Текст платформенной ошибки и значения не сохраняются.
class PinStoreException implements Exception {
  const PinStoreException(this.operation);

  final PinStoreOperation operation;

  @override
  String toString() => 'PinStoreException(${operation.name})';
}

/// Код в iOS Keychain в том же режиме, что токен ([SecureTokenStore.iosOptions]: `first_unlock_this_device`, без iCloud Keychain),
/// четырьмя отдельными записями.
class SecurePinStore implements PinStore {
  SecurePinStore({
    this._storage = const FlutterSecureStorage(
      iOptions: SecureTokenStore.iosOptions,
    ),
  });

  static const String recordKey = 'app_pin_record_v1';
  static const String failuresKey = 'app_pin_failures_v1';
  static const String pauseKey = 'app_pin_pause_until_v1';
  static const String faceIdKey = 'app_pin_face_id_v1';
  static const String autoLockKey = 'app_pin_autolock_v1';

  /// Все ключи, которые стирает [deleteAll].
  static const List<String> allKeys = [
    recordKey,
    failuresKey,
    pauseKey,
    faceIdKey,
    autoLockKey,
  ];

  final FlutterSecureStorage _storage;

  @visibleForTesting
  FlutterSecureStorage get storage => _storage;

  Future<String?> _read(String key) async {
    try {
      return await _storage.read(key: key);
    } on PlatformException {
      throw const PinStoreException(PinStoreOperation.read);
    }
  }

  Future<void> _write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } on PlatformException {
      throw const PinStoreException(PinStoreOperation.write);
    }
  }

  Future<void> _delete(String key) async {
    try {
      await _storage.delete(key: key);
    } on PlatformException {
      throw const PinStoreException(PinStoreOperation.delete);
    }
  }

  @override
  Future<PinRecord?> readRecord() async =>
      PinRecord.parse(await _read(recordKey));

  @override
  Future<void> writeRecord(PinRecord record) =>
      _write(recordKey, record.encode());

  @override
  Future<int> readFailures() async {
    final value = int.tryParse(await _read(failuresKey) ?? '');
    return (value == null || value < 0) ? 0 : value;
  }

  @override
  Future<void> writeFailures(int failures) =>
      _write(failuresKey, '${failures < 0 ? 0 : failures}');

  @override
  Future<DateTime?> readPauseUntil() async {
    final millis = int.tryParse(await _read(pauseKey) ?? '');
    if (millis == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
  }

  @override
  Future<void> writePauseUntil(DateTime? until) => until == null
      ? _delete(pauseKey)
      : _write(pauseKey, '${until.toUtc().millisecondsSinceEpoch}');

  @override
  Future<bool> readFaceId() async => (await _read(faceIdKey)) == 'on';

  @override
  Future<void> writeFaceId(bool enabled) =>
      enabled ? _write(faceIdKey, 'on') : _delete(faceIdKey);

  @override
  Future<AutoLock> readAutoLock() async =>
      AutoLock.fromCode(await _read(autoLockKey));

  @override
  Future<void> writeAutoLock(AutoLock value) => _write(autoLockKey, value.code);

  @override
  Future<void> deleteAll() async {
    var failed = false;
    for (final key in allKeys) {
      try {
        await _delete(key);
      } on PinStoreException {
        failed = true;
      }
    }
    if (failed) throw const PinStoreException(PinStoreOperation.delete);
  }
}
