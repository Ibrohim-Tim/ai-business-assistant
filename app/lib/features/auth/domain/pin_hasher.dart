import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:equatable/equatable.dart';

/// Число итераций PBKDF2-HMAC-SHA256 для новых записей. Подобрано замером на компьютере (см. `docs/design/DESIGN.md`, «Свой код
/// входа»): на телефоне время не измерялось. Число лежит в самой записи, поэтому его можно менять без миграции: старые записи
/// проверяются со своим числом.
const int pinHashIterations = 120000;

/// Длина соли и результата в байтах.
const int pinSaltLength = 16;
const int pinHashLength = 32;

/// Предел итераций в записи: разбор отвергает записи с меньшим или большим числом.
const int pinMaxIterations = 10000000;

/// Запись кода в Keychain: только соль, число итераций и результат PBKDF2. Сам код в ней нет.
class PinRecord extends Equatable {
  PinRecord({
    required this.iterations,
    required List<int> salt,
    required List<int> hash,
  }) : salt = Uint8List.fromList(salt),
       hash = Uint8List.fromList(hash);

  static const String algorithm = 'pbkdf2-sha256';

  final int iterations;
  final Uint8List salt;
  final Uint8List hash;

  /// Строка для Keychain: `pbkdf2-sha256$<итерации>$<соль base64>$<результат base64>`.
  String encode() =>
      '$algorithm\$$iterations\$${base64.encode(salt)}\$${base64.encode(hash)}';

  /// Разбор строки из Keychain; `null`, если она не такого вида (испорчена, другая версия, неверные длины).
  static PinRecord? parse(String? text) {
    if (text == null) return null;
    final parts = text.split(r'$');
    if (parts.length != 4 || parts[0] != algorithm) return null;
    final iterations = int.tryParse(parts[1]);
    if (iterations == null || iterations < 1 || iterations > pinMaxIterations) {
      return null;
    }
    try {
      final salt = base64.decode(parts[2]);
      final hash = base64.decode(parts[3]);
      if (salt.length != pinSaltLength || hash.length != pinHashLength) {
        return null;
      }
      return PinRecord(iterations: iterations, salt: salt, hash: hash);
    } on FormatException {
      return null;
    }
  }

  /// Хеш и соль не попадают в вывод.
  @override
  String toString() => 'PinRecord(iterations: $iterations)';

  @override
  List<Object?> get props => [iterations, salt, hash];
}

/// PBKDF2 с HMAC-SHA256 (RFC 8018, раздел 5.2). Чистая функция, без обращения к платформе: считается долго, поэтому вызывающий
/// код запускает её вне потока интерфейса ([Pbkdf2PinHasher]).
Uint8List pbkdf2Sha256(
  List<int> password,
  List<int> salt,
  int iterations,
  int length,
) {
  if (iterations < 1) throw ArgumentError.value(iterations, 'iterations');
  if (length < 1) throw ArgumentError.value(length, 'length');
  final hmac = Hmac(sha256, password);
  const blockSize = 32;
  final blocks = (length + blockSize - 1) ~/ blockSize;
  final out = Uint8List(blocks * blockSize);
  for (var block = 1; block <= blocks; block++) {
    var u = hmac.convert([
      ...salt,
      (block >> 24) & 0xff,
      (block >> 16) & 0xff,
      (block >> 8) & 0xff,
      block & 0xff,
    ]).bytes;
    final t = Uint8List.fromList(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < blockSize; j++) {
        t[j] ^= u[j];
      }
    }
    out.setRange((block - 1) * blockSize, block * blockSize, t);
  }
  return Uint8List.sublistView(out, 0, length);
}

/// Сравнение за время, не зависящее от того, где значения различаются: накапливает XOR по всей длине, без раннего выхода.
/// Разная длина — сразу `false` (длины результата не секрет).
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

/// Хеширование и проверка кода. Интерфейс нужен тестам: настоящий хешер считает в отдельном изоляте, а тесты на поддельном времени
/// его не дожидаются.
abstract interface class PinHasher {
  /// Новая запись для [pin]: случайная соль, число итераций по умолчанию.
  Future<PinRecord> create(String pin);

  /// Совпадает ли [pin] с записью (со своей солью и своим числом итераций записи); сравнение за постоянное время.
  Future<bool> verify(String pin, PinRecord record);
}

/// PBKDF2-HMAC-SHA256 вне потока интерфейса (`Isolate.run`).
class Pbkdf2PinHasher implements PinHasher {
  Pbkdf2PinHasher({this.iterations = pinHashIterations, Random? random})
    : _random = random ?? Random.secure();

  /// Число итераций для новых записей.
  final int iterations;
  final Random _random;

  @override
  Future<PinRecord> create(String pin) async {
    final salt = Uint8List.fromList(
      List<int>.generate(pinSaltLength, (_) => _random.nextInt(256)),
    );
    final hash = await _derive(pin, salt, iterations);
    return PinRecord(iterations: iterations, salt: salt, hash: hash);
  }

  @override
  Future<bool> verify(String pin, PinRecord record) async {
    final hash = await _derive(pin, record.salt, record.iterations);
    return constantTimeEquals(hash, record.hash);
  }

  static Future<Uint8List> _derive(String pin, Uint8List salt, int iterations) {
    final password = utf8.encode(pin);
    return Isolate.run(
      () => pbkdf2Sha256(password, salt, iterations, pinHashLength),
    );
  }
}
