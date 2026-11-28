import 'package:app/core/storage/install_marker.dart';
import 'package:app/core/storage/token_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_first_name_store.dart';
import '../../support/fake_pin_store.dart';

class _Tokens implements TokenStore {
  _Tokens(this.events, {this.token, this.failDelete = false});

  final List<String> events;
  String? token;
  final bool failDelete;

  @override
  Future<String?> read() async => token;

  @override
  Future<void> write(String value) async => token = value;

  @override
  Future<void> delete() async {
    events.add('delete');
    if (failDelete) throw const TokenStoreException(TokenStoreOperation.delete);
    token = null;
  }
}

class _Marker implements InstallMarker {
  _Marker(this.events, {this.value = false});

  final List<String> events;
  bool value;

  @override
  Future<bool> isSet() async {
    events.add('isSet');
    return value;
  }

  @override
  Future<void> set() async {
    events.add('set');
    value = true;
  }
}

void main() {
  group('clearTokenOnFirstRun', () {
    test(
      'первый запуск: сначала стирается токен, потом ставится признак',
      () async {
        final events = <String>[];
        final tokens = _Tokens(
          events,
          token: 'left-over-from-previous-install',
        );
        final marker = _Marker(events);

        final ran = await clearTokenOnFirstRun(
          tokens: tokens,
          names: FakeFirstNameStore(),
          pins: FakePinStore(),
          marker: marker,
        );

        expect(ran, isTrue);
        expect(events, ['isSet', 'delete', 'set']);
        expect(tokens.token, isNull);
        expect(marker.value, isTrue);
      },
    );

    test(
      'если стереть не удалось, признак не ставится и ошибка не скрывается',
      () async {
        final events = <String>[];
        final tokens = _Tokens(events, token: 't', failDelete: true);
        final marker = _Marker(events);

        await expectLater(
          clearTokenOnFirstRun(
            tokens: tokens,
            names: FakeFirstNameStore(),
            pins: FakePinStore(),
            marker: marker,
          ),
          throwsA(isA<TokenStoreException>()),
        );

        expect(events, ['isSet', 'delete']);
        expect(marker.value, isFalse);
        expect(tokens.token, 't');
      },
    );

    test('повторный запуск: токен не трогается', () async {
      final events = <String>[];
      final tokens = _Tokens(events, token: 'valid-session-token');
      final marker = _Marker(events, value: true);

      final ran = await clearTokenOnFirstRun(
        tokens: tokens,
        names: FakeFirstNameStore(),
        pins: FakePinStore(),
        marker: marker,
      );

      expect(ran, isFalse);
      expect(events, ['isSet']);
      expect(tokens.token, 'valid-session-token');
    });

    test('после неудачного первого запуска проверка повторяется', () async {
      final events = <String>[];
      final marker = _Marker(events);
      await expectLater(
        clearTokenOnFirstRun(
          tokens: _Tokens(events, failDelete: true),
          names: FakeFirstNameStore(),
          pins: FakePinStore(),
          marker: marker,
        ),
        throwsA(isA<TokenStoreException>()),
      );
      events.clear();

      final ran = await clearTokenOnFirstRun(
        tokens: _Tokens(events),
        names: FakeFirstNameStore(),
        pins: FakePinStore(),
        marker: marker,
      );

      expect(ran, isTrue);
      expect(events, ['isSet', 'delete', 'set']);
    });
  });

  group('clearTokenOnFirstRun: имя собственника', () {
    test('первый запуск стирает и токен, и имя; имя после токена, признак последним', () async {
      final events = <String>[];
      final names = FakeFirstNameStore(value: 'Алексей');
      final marker = _Marker(events);
      await clearTokenOnFirstRun(
        tokens: _Tokens(events, token: 't'),
        names: names,
        pins: FakePinStore(),
        marker: marker,
      );
      expect(names.value, isNull);
      expect(names.calls, ['delete']);
      expect(events, ['isSet', 'delete', 'set']);
    });

    test('повторный запуск имя не трогает', () async {
      final names = FakeFirstNameStore(value: 'Алексей');
      final ran = await clearTokenOnFirstRun(
        tokens: _Tokens([], token: 't'),
        names: names,
        pins: FakePinStore(),
        marker: _Marker([], value: true),
      );
      expect(ran, isFalse);
      expect(names.value, 'Алексей');
      expect(names.calls, isEmpty);
    });

    test('сбой стирания имени проверку не останавливает: признак ставится, токен стёрт', () async {
      final events = <String>[];
      final names = FakeFirstNameStore(value: 'Алексей')..failDelete = true;
      final tokens = _Tokens(events, token: 't');
      final marker = _Marker(events);
      final ran = await clearTokenOnFirstRun(
        tokens: tokens,
        names: names,
        pins: FakePinStore(),
        marker: marker,
      );
      expect(ran, isTrue);
      expect(tokens.token, isNull);
      expect(marker.value, isTrue);
    });

    test('токен стереть не удалось: признак не ставится, имя стирается, код остаётся (8В: без токена код не трогают)', () async {
      final events = <String>[];
      final names = FakeFirstNameStore(value: 'Алексей');
      final pins = FakePinStore(failures: 3, faceId: true);
      final marker = _Marker(events);
      await expectLater(
        clearTokenOnFirstRun(
          tokens: _Tokens(events, token: 't', failDelete: true),
          names: names,
          pins: pins,
          marker: marker,
        ),
        throwsA(isA<TokenStoreException>()),
      );
      expect(names.value, isNull);
      expect(pins.isEmpty, isFalse);
      expect(marker.value, isFalse);
    });
  });

  group('clearTokenOnFirstRun: код входа', () {
    test(
      'первый запуск стирает запись кода, счётчик, паузу и Face ID',
      () async {
        final pins = FakePinStore(
          failures: 4,
          pauseUntil: DateTime.utc(2026, 11, 3),
          faceId: true,
        );
        final ran = await clearTokenOnFirstRun(
          tokens: _Tokens([], token: 't'),
          names: FakeFirstNameStore(),
          pins: pins,
          marker: _Marker([]),
        );
        expect(ran, isTrue);
        expect(pins.isEmpty, isTrue);
        expect(pins.calls, ['deleteAll']);
      },
    );

    test('повторный запуск код не трогает', () async {
      final pins = FakePinStore(failures: 4, faceId: true);
      await clearTokenOnFirstRun(
        tokens: _Tokens([], token: 't'),
        names: FakeFirstNameStore(),
        pins: pins,
        marker: _Marker([], value: true),
      );
      expect(pins.failures, 4);
      expect(pins.faceId, isTrue);
      expect(pins.calls, isEmpty);
    });

    test('сбой стирания кода проверку не останавливает: токен стёрт, признак стоит', () async {
      final pins = FakePinStore(faceId: true)..failDelete = true;
      final tokens = _Tokens([], token: 't');
      final marker = _Marker([]);
      final ran = await clearTokenOnFirstRun(
        tokens: tokens,
        names: FakeFirstNameStore(),
        pins: pins,
        marker: marker,
      );
      expect(ran, isTrue);
      expect(tokens.token, isNull);
      expect(marker.value, isTrue);
    });
  });

  group('PreferencesInstallMarker', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('по умолчанию не поставлен, после set поставлен', () async {
      final marker = PreferencesInstallMarker();
      expect(await marker.isSet(), isFalse);
      await marker.set();
      expect(await marker.isSet(), isTrue);
    });

    test('хранится в SharedPreferences под фиксированным ключом', () async {
      await PreferencesInstallMarker().set();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(PreferencesInstallMarker.key), isTrue);
      expect(prefs.getKeys(), {PreferencesInstallMarker.key});
    });

    test('признак, поставленный раньше, виден', () async {
      SharedPreferences.setMockInitialValues({
        PreferencesInstallMarker.key: true,
      });
      expect(await PreferencesInstallMarker().isSet(), isTrue);
    });
  });
}
