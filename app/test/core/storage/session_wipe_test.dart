import 'package:app/core/storage/session_wipe.dart';
import 'package:app/core/storage/token_store.dart';
import 'package:app/features/auth/domain/auto_lock.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_first_name_store.dart';
import '../../support/fake_pin_hasher.dart';
import '../../support/fake_pin_store.dart';

class _Tokens implements TokenStore {
  _Tokens(this.log, {this.fail = false});

  final List<String> log;
  final bool fail;

  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String token) async {}

  @override
  Future<void> delete() async {
    log.add('token');
    if (fail) throw const TokenStoreException(TokenStoreOperation.delete);
  }
}

void main() {
  FakePinStore filledPins() => FakePinStore(
    record: FakePinHasher().recordFor('48215'),
    failures: 6,
    pauseUntil: DateTime.utc(2026, 11, 3),
    faceId: true,
    autoLock: AutoLock.fifteenMinutes,
  );

  test(
    'стирает токен, имя, запись кода, счётчик, паузу, Face ID и автоблокировку',
    () async {
      final log = <String>[];
      final names = FakeFirstNameStore(value: 'Алексей');
      final pins = filledPins();
      final result = await wipeSessionData(
        tokens: _Tokens(log),
        names: names,
        pins: pins,
      );
      expect(log, ['token']);
      expect(names.value, isNull);
      expect(pins.isEmpty, isTrue);
      expect(result.pin && result.token && result.name, isTrue);
    },
  );

  test('порядок: сначала токен, потом имя, потом код (8В)', () async {
    final log = <String>[];
    final names = _OrderedNames(log);
    final pins = _OrderedPins(log);
    await wipeSessionData(tokens: _Tokens(log), names: names, pins: pins);
    expect(log, ['token', 'name', 'pins']);
  });

  test('сбой одного элемента не мешает остальным, итог по каждому', () async {
    final names = FakeFirstNameStore(value: 'Алексей');
    final pins = filledPins()..failDelete = true;
    final result = await wipeSessionData(
      tokens: _Tokens([]),
      names: names,
      pins: pins,
    );
    expect(result.pin, isFalse);
    expect(result.token, isTrue);
    expect(result.name, isTrue);
    expect(names.value, isNull);

    final log = <String>[];
    final tokenFails = await wipeSessionData(
      tokens: _Tokens(log, fail: true),
      names: FakeFirstNameStore(value: 'x')..failDelete = true,
      pins: filledPins(),
    );
    expect(tokenFails.token, isFalse);
    expect(tokenFails.name, isFalse);
    expect(tokenFails.pin, isFalse, reason: 'код не трогали: токен остался');
  });

  test('токен не стёрся: код остаётся (иначе токен без кода открыл бы создание нового кода без кода активации), имя всё равно стирается', () async {
    final names = FakeFirstNameStore(value: 'Алексей');
    final pins = filledPins();
    final result = await wipeSessionData(
      tokens: _Tokens([], fail: true),
      names: names,
      pins: pins,
    );
    expect(result.token, isFalse);
    expect(result.pin, isFalse);
    expect(pins.isEmpty, isFalse, reason: 'запись кода на месте');
    expect(pins.failures, 6, reason: 'счётчик на месте');
    expect(pins.faceId, isTrue);
    expect(names.value, isNull);
  });
}

class _OrderedNames extends FakeFirstNameStore {
  _OrderedNames(this.log);

  final List<String> log;

  @override
  Future<void> delete() async {
    log.add('name');
    await super.delete();
  }
}

class _OrderedPins extends FakePinStore {
  _OrderedPins(this.log);

  final List<String> log;

  @override
  Future<void> deleteAll() async {
    log.add('pins');
    await super.deleteAll();
  }
}
