import 'package:app/core/storage/first_name_store.dart';
import 'package:app/core/storage/token_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

// Имя собственника в Keychain: тот же режим, что у токена, отдельный ключ, нормализация при записи и чтении, типизированные
// ошибки без текста платформы и без значения. Имена выдуманные.

class _MockStorage extends Mock implements FlutterSecureStorage {}

void main() {
  late _MockStorage storage;
  late SecureFirstNameStore store;
  const key = SecureFirstNameStore.storageKey;

  setUp(() {
    storage = _MockStorage();
    store = SecureFirstNameStore(storage: storage);
  });

  group('параметры Keychain', () {
    test('по умолчанию создаётся с теми же параметрами, что у токена (тот же объект)', () {
      expect(
        SecureFirstNameStore().storage.iOptions,
        same(SecureTokenStore.iosOptions),
      );
    });

    test('режим first_unlock_this_device, без iCloud Keychain', () {
      final map = SecureFirstNameStore().storage.iOptions.toMap();
      expect(map['accessibility'], 'first_unlock_this_device');
      expect(map['synchronizable'], 'false');
      expect(map.containsKey('groupId'), isFalse);
      expect(map, SecureTokenStore.iosOptions.toMap());
    });

    test('ключ свой, не совпадает с ключом токена', () {
      expect(key, 'owner_first_name_v1');
      expect(key, isNot(SecureTokenStore.storageKey));
    });
  });

  group('чтение, запись, удаление', () {
    test('read отдаёт сохранённое имя под своим ключом', () async {
      when(() => storage.read(key: key)).thenAnswer((_) async => 'Алексей');
      expect(await store.read(), 'Алексей');
      verify(() => storage.read(key: key)).called(1);
    });

    test('read: нет значения, пустая строка, из пробелов — null', () async {
      for (final raw in [null, '', '   ', '\t\n']) {
        when(() => storage.read(key: key)).thenAnswer((_) async => raw);
        expect(await store.read(), isNull, reason: '$raw');
      }
    });

    test('read нормализует старое или испорченное значение: пробелы по краям и 40 рун', () async {
      when(() => storage.read(key: key))
          .thenAnswer((_) async => '  Алексей \n');
      expect(await store.read(), 'Алексей');
      when(() => storage.read(key: key)).thenAnswer((_) async => 'Я' * 60);
      expect(await store.read(), 'Я' * 40);
    });

    test('write сохраняет имя под тем же ключом', () async {
      when(() => storage.write(key: key, value: 'Алексей'))
          .thenAnswer((_) async {});
      await store.write('Алексей');
      verify(() => storage.write(key: key, value: 'Алексей')).called(1);
    });

    test(
      'write нормализует: пробелы по краям обрезаются, длиннее 40 рун режется',
      () async {
        when(
          () => storage.write(
            key: key,
            value: any(named: 'value'),
          ),
        ).thenAnswer((_) async {});
        await store.write('  Алексей  ');
        await store.write('Ю' * 50);
        verify(() => storage.write(key: key, value: 'Алексей')).called(1);
        verify(() => storage.write(key: key, value: 'Ю' * 40)).called(1);
      },
    );

    test('пустое имя не записывается: ArgumentError, в хранилище ничего не уходит, значения в сообщении нет', () async {
      for (final empty in ['', '   ', '\t']) {
        try {
          await store.write(empty);
          fail('ожидался ArgumentError для ${empty.codeUnits}');
        } on ArgumentError catch (e) {
          expect(
            e.toString(),
            isNot(contains(empty.isEmpty ? '\u0000' : empty)),
          );
        }
      }
      verifyNever(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      );
    });

    test('delete удаляет свой ключ и только его', () async {
      when(() => storage.delete(key: key)).thenAnswer((_) async {});
      await store.delete();
      verify(() => storage.delete(key: key)).called(1);
      verifyNever(() => storage.delete(key: SecureTokenStore.storageKey));
    });
  });

  group('сбои платформы', () {
    final failure = PlatformException(
      code: 'keychain',
      message: 'MARKER-secret-text',
    );

    test('read, write и delete превращаются в FirstNameStoreException без текста платформы и без имени', () async {
      when(() => storage.read(key: key)).thenThrow(failure);
      when(
        () => storage.write(
          key: key,
          value: any(named: 'value'),
        ),
      ).thenThrow(failure);
      when(() => storage.delete(key: key)).thenThrow(failure);

      final cases = <FirstNameStoreOperation, Future<void> Function()>{
        FirstNameStoreOperation.read: () => store.read(),
        FirstNameStoreOperation.write: () => store.write('Секретоимя'),
        FirstNameStoreOperation.delete: () => store.delete(),
      };
      for (final entry in cases.entries) {
        try {
          await entry.value();
          fail('ожидалось исключение: ${entry.key}');
        } on FirstNameStoreException catch (e) {
          expect(e.operation, entry.key);
          expect(e.toString(), isNot(contains('MARKER')));
          expect(e.toString(), isNot(contains('Секрет')));
          expect(e.toString(), 'FirstNameStoreException(${entry.key.name})');
        }
      }
    });

    test(
      'исключение не Platform (ошибка программиста) не маскируется',
      () async {
        when(() => storage.read(key: key)).thenThrow(StateError('x'));
        await expectLater(store.read(), throwsA(isA<StateError>()));
      },
    );
  });
}
