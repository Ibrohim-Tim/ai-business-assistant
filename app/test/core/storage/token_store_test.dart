import 'package:app/core/storage/token_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockStorage extends Mock implements FlutterSecureStorage {}

void main() {
  late _MockStorage storage;
  late SecureTokenStore store;
  const key = SecureTokenStore.storageKey;

  setUp(() {
    storage = _MockStorage();
    store = SecureTokenStore(storage: storage);
  });

  group('параметры Keychain', () {
    test('после первой разблокировки, только это устройство, без синхронизации с iCloud и без код-пароля', () {
      final map = SecureTokenStore.iosOptions.toMap();
      expect(map['accessibility'], 'first_unlock_this_device');
      expect(
        map['accessibility'],
        isNot('passcode'),
        reason: 'телефон без код-пароля должен работать (8А)',
      );
      expect(map['synchronizable'], 'false');
      expect(
        map.containsKey('groupId'),
        isFalse,
        reason: 'общий доступ между приложениями не нужен',
      );
    });

    test('хранилище по умолчанию создаётся именно с этими параметрами', () {
      expect(
        SecureTokenStore().storage.iOptions,
        same(SecureTokenStore.iosOptions),
      );
    });
  });

  group('чтение, запись, удаление', () {
    test('read отдаёт сохранённое значение под ожидаемым ключом', () async {
      when(() => storage.read(key: key)).thenAnswer((_) async => 'token-value');
      expect(await store.read(), 'token-value');
      verify(() => storage.read(key: key)).called(1);
    });

    test('read: нет значения или пустая строка — null', () async {
      when(() => storage.read(key: key)).thenAnswer((_) async => null);
      expect(await store.read(), isNull);
      when(() => storage.read(key: key)).thenAnswer((_) async => '');
      expect(await store.read(), isNull);
    });

    test('write сохраняет токен под тем же ключом', () async {
      when(() => storage.write(key: key, value: 'token-value'))
          .thenAnswer((_) async {});
      await store.write('token-value');
      verify(() => storage.write(key: key, value: 'token-value')).called(1);
    });

    test('пустой токен не записывается', () async {
      expect(() => store.write(''), throwsArgumentError);
      verifyNever(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      );
    });

    test('delete удаляет ключ', () async {
      when(() => storage.delete(key: key)).thenAnswer((_) async {});
      await store.delete();
      verify(() => storage.delete(key: key)).called(1);
    });
  });

  group('сбои платформы', () {
    final failure = PlatformException(
      code: 'keychain',
      message: 'MARKER-secret-text',
    );

    test('read, write и delete превращаются в TokenStoreException без текста платформы', () async {
      when(() => storage.read(key: key)).thenThrow(failure);
      when(
        () => storage.write(
          key: key,
          value: any(named: 'value'),
        ),
      ).thenThrow(failure);
      when(() => storage.delete(key: key)).thenThrow(failure);

      final cases = <TokenStoreOperation, Future<void> Function()>{
        TokenStoreOperation.read: () => store.read(),
        TokenStoreOperation.write: () => store.write('t'),
        TokenStoreOperation.delete: () => store.delete(),
      };
      for (final entry in cases.entries) {
        try {
          await entry.value();
          fail('ожидалось исключение: ${entry.key}');
        } on TokenStoreException catch (e) {
          expect(e.operation, entry.key);
          expect(e.toString(), isNot(contains('MARKER')));
        }
      }
    });
  });
}
