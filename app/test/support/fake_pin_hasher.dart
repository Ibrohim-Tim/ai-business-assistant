import 'dart:async';

import 'package:app/features/auth/domain/pin_hasher.dart';

/// Поддельный хешер: без изолята и без настоящего расчёта (тесты на поддельном времени не дожидаются изолята). «Хеш» — сам код,
/// дополненный нулями; этого хватает, чтобы различать верный и неверный код. Настоящий PBKDF2 проверяют отдельные тесты
/// (`test/features/auth/domain/pin_hasher_test.dart`).
class FakePinHasher implements PinHasher {
  /// Журнал: `create`, `verify`.
  final List<String> calls = [];

  /// Если задан, `verify` ждёт его завершения (проверка идёт «долго»).
  Completer<void>? holdVerify;

  /// Расчёт «не удался» (изолят упал): `create` и `verify` бросают ошибку.
  bool failCreate = false;
  bool failVerify = false;

  /// Отдаёт запись для [pin] без обращения к журналу (для подготовки данных теста).
  PinRecord recordFor(String pin) => PinRecord(
    iterations: 1,
    salt: List<int>.filled(pinSaltLength, 7),
    hash: _hash(pin),
  );

  static List<int> _hash(String pin) => List<int>.generate(
    pinHashLength,
    (i) => i < pin.length ? pin.codeUnitAt(i) : 0,
  );

  @override
  Future<PinRecord> create(String pin) async {
    calls.add('create');
    if (failCreate) throw StateError('hash failed');
    return recordFor(pin);
  }

  @override
  Future<bool> verify(String pin, PinRecord record) async {
    calls.add('verify');
    if (failVerify) throw StateError('hash failed');
    final hold = holdVerify;
    if (hold != null) await hold.future;
    return constantTimeEquals(_hash(pin), record.hash);
  }
}
