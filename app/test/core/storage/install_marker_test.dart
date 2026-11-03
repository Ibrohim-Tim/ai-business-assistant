import 'package:app/core/storage/install_marker.dart';
import 'package:app/core/storage/token_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

        final ran = await clearTokenOnFirstRun(tokens: tokens, marker: marker);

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
          clearTokenOnFirstRun(tokens: tokens, marker: marker),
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

      final ran = await clearTokenOnFirstRun(tokens: tokens, marker: marker);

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
          marker: marker,
        ),
        throwsA(isA<TokenStoreException>()),
      );
      events.clear();

      final ran = await clearTokenOnFirstRun(
        tokens: _Tokens(events),
        marker: marker,
      );

      expect(ran, isTrue);
      expect(events, ['isSet', 'delete', 'set']);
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
