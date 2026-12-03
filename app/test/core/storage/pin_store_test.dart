import 'package:app/core/storage/pin_store.dart';
import 'package:app/core/storage/token_store.dart';
import 'package:app/features/auth/domain/auto_lock.dart';
import 'package:app/features/auth/domain/pin_hasher.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockStorage extends Mock implements FlutterSecureStorage {}

PinRecord _record() => PinRecord(
  iterations: 500,
  salt: List<int>.generate(pinSaltLength, (i) => i + 3),
  hash: List<int>.generate(pinHashLength, (i) => 200 - i),
);

void main() {
  late _MockStorage storage;
  late SecurePinStore store;

  setUp(() {
    storage = _MockStorage();
    store = SecurePinStore(storage: storage);
    when(
      () => storage.write(
        key: any(named: 'key'),
        value: any(named: 'value'),
      ),
    ).thenAnswer((_) async {});
    when(() => storage.delete(key: any(named: 'key'))).thenAnswer((_) async {});
  });

  group('параметры Keychain', () {
    test('те же, что у токена: после первой разблокировки, только это устройство, без iCloud', () {
      final map = SecureTokenStore.iosOptions.toMap();
      expect(map['accessibility'], 'first_unlock_this_device');
      expect(map['synchronizable'], 'false');
      expect(
        SecurePinStore().storage.iOptions,
        same(SecureTokenStore.iosOptions),
      );
    });

    test('пять отдельных записей со своими ключами, не совпадающими с токеном и именем', () {
      expect(SecurePinStore.allKeys, hasLength(5));
      expect(SecurePinStore.allKeys.toSet(), hasLength(5));
      expect(
        SecurePinStore.allKeys,
        isNot(contains(SecureTokenStore.storageKey)),
      );
      expect(SecurePinStore.allKeys, [
        'app_pin_record_v1',
        'app_pin_failures_v1',
        'app_pin_pause_until_v1',
        'app_pin_face_id_v1',
        'app_pin_autolock_v1',
      ]);
    });
  });

  group('запись кода', () {
    test('читается и пишется строкой записи', () async {
      final record = _record();
      await store.writeRecord(record);
      verify(
        () => storage.write(
          key: SecurePinStore.recordKey,
          value: record.encode(),
        ),
      ).called(1);
      when(() => storage.read(key: SecurePinStore.recordKey))
          .thenAnswer((_) async => record.encode());
      expect(await store.readRecord(), record);
    });

    test('нет записи или она испорчена: null', () async {
      when(() => storage.read(key: SecurePinStore.recordKey))
          .thenAnswer((_) async => null);
      expect(await store.readRecord(), isNull);
      when(() => storage.read(key: SecurePinStore.recordKey))
          .thenAnswer((_) async => 'junk');
      expect(await store.readRecord(), isNull);
    });

    test('сам код в Keychain не пишется: только строка записи', () async {
      await store.writeRecord(_record());
      final written =
          verify(
                () => storage.write(
                  key: SecurePinStore.recordKey,
                  value: captureAny(named: 'value'),
                ),
              ).captured.single
              as String;
      expect(written, startsWith('pbkdf2-sha256\$500\$'));
    });
  });

  group('счётчик неверных вводов', () {
    test('число читается как есть; нет значения, мусор и минус — 0', () async {
      when(() => storage.read(key: SecurePinStore.failuresKey))
          .thenAnswer((_) async => '7');
      expect(await store.readFailures(), 7);
      for (final raw in [null, '', 'abc', '-3', '1.5']) {
        when(() => storage.read(key: SecurePinStore.failuresKey))
            .thenAnswer((_) async => raw);
        expect(await store.readFailures(), 0, reason: '$raw');
      }
    });

    test('пишется числом', () async {
      await store.writeFailures(4);
      verify(() => storage.write(key: SecurePinStore.failuresKey, value: '4'))
          .called(1);
      await store.writeFailures(-2);
      verify(() => storage.write(key: SecurePinStore.failuresKey, value: '0'))
          .called(1);
    });
  });

  group('конец паузы', () {
    test('пишется миллисекундами UTC и читается обратно', () async {
      final until = DateTime.utc(2026, 11, 3, 12, 0, 30);
      await store.writePauseUntil(until);
      verify(
        () => storage.write(
          key: SecurePinStore.pauseKey,
          value: '${until.millisecondsSinceEpoch}',
        ),
      ).called(1);
      when(() => storage.read(key: SecurePinStore.pauseKey))
          .thenAnswer((_) async => '${until.millisecondsSinceEpoch}');
      expect(await store.readPauseUntil(), until);
    });

    test(
      'null стирает запись; нет значения и мусор читаются как «паузы нет»',
      () async {
        await store.writePauseUntil(null);
        verify(() => storage.delete(key: SecurePinStore.pauseKey)).called(1);
        for (final raw in [null, '', 'x']) {
          when(() => storage.read(key: SecurePinStore.pauseKey))
              .thenAnswer((_) async => raw);
          expect(await store.readPauseUntil(), isNull, reason: '$raw');
        }
      },
    );
  });

  group('Face ID', () {
    test('включён — запись есть, выключен — записи нет', () async {
      await store.writeFaceId(true);
      verify(() => storage.write(key: SecurePinStore.faceIdKey, value: 'on'))
          .called(1);
      await store.writeFaceId(false);
      verify(() => storage.delete(key: SecurePinStore.faceIdKey)).called(1);
    });

    test('читается только «on»', () async {
      when(() => storage.read(key: SecurePinStore.faceIdKey))
          .thenAnswer((_) async => 'on');
      expect(await store.readFaceId(), isTrue);
      for (final raw in [null, '', 'off', 'ON', 'true', '1']) {
        when(() => storage.read(key: SecurePinStore.faceIdKey))
            .thenAnswer((_) async => raw);
        expect(await store.readFaceId(), isFalse, reason: '$raw');
      }
    });
  });

  group('автоблокировка', () {
    test('пишется кодом значения', () async {
      for (final v in AutoLock.values) {
        await store.writeAutoLock(v);
        verify(
          () => storage.write(key: SecurePinStore.autoLockKey, value: v.code),
        ).called(1);
      }
    });

    test('читается; нет значения и мусор — 5 минут', () async {
      when(() => storage.read(key: SecurePinStore.autoLockKey))
          .thenAnswer((_) async => '15m');
      expect(await store.readAutoLock(), AutoLock.fifteenMinutes);
      for (final raw in [null, '', '0', 'never', '5M', '999']) {
        when(() => storage.read(key: SecurePinStore.autoLockKey))
            .thenAnswer((_) async => raw);
        expect(
          await store.readAutoLock(),
          AutoLock.fiveMinutes,
          reason: '$raw',
        );
      }
    });

    test('сбой записи — PinStoreException без текста платформы', () async {
      when(
        () => storage.write(
          key: SecurePinStore.autoLockKey,
          value: any(named: 'value'),
        ),
      ).thenThrow(PlatformException(code: 'x', message: 'MARKER-secret'));
      await expectLater(
        store.writeAutoLock(AutoLock.immediately),
        throwsA(isA<PinStoreException>()),
      );
    });
  });

  group('deleteAll', () {
    test('стирает все записи, включая автоблокировку', () async {
      await store.deleteAll();
      for (final key in SecurePinStore.allKeys) {
        verify(() => storage.delete(key: key)).called(1);
      }
    });

    test(
      'сбой одной записи не останавливает остальные, ошибка бросается в конце',
      () async {
        when(() => storage.delete(key: SecurePinStore.failuresKey))
            .thenThrow(PlatformException(code: 'x', message: 'MARKER-secret'));
        await expectLater(store.deleteAll(), throwsA(isA<PinStoreException>()));
        for (final key in SecurePinStore.allKeys) {
          verify(() => storage.delete(key: key)).called(1);
        }
      },
    );
  });

  group('сбои платформы', () {
    final failure = PlatformException(
      code: 'keychain',
      message: 'MARKER-secret-text',
    );

    test('превращаются в PinStoreException без текста платформы', () async {
      when(() => storage.read(key: any(named: 'key'))).thenThrow(failure);
      when(
        () => storage.write(
          key: any(named: 'key'),
          value: any(named: 'value'),
        ),
      ).thenThrow(failure);
      when(() => storage.delete(key: any(named: 'key'))).thenThrow(failure);
      final cases = <PinStoreOperation, Future<void> Function()>{
        PinStoreOperation.read: () async => store.readRecord(),
        PinStoreOperation.write: () => store.writeFailures(1),
        PinStoreOperation.delete: () => store.writePauseUntil(null),
      };
      for (final entry in cases.entries) {
        try {
          await entry.value();
          fail('ожидалось исключение: ${entry.key}');
        } on PinStoreException catch (e) {
          expect(e.operation, entry.key);
          expect(e.toString(), isNot(contains('MARKER')));
        }
      }
    });
  });
}
