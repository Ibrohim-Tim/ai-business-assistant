import 'dart:convert';
import 'dart:typed_data';

import 'package:app/features/auth/domain/pin_hasher.dart';
import 'package:flutter_test/flutter_test.dart';

// PBKDF2-HMAC-SHA256 и запись кода. Векторы: RFC 7914, раздел 11 (`passwd`/`salt`, c=1, 64 байта; `Password`/`NaCl`, c=80000, 64
// байта) и общеизвестные для SHA-256 (`password`/`salt`, c=1, 2, 4096, 32 байта); все они сверены с `hashlib.pbkdf2_hmac` Python.
// Коды выдуманные.

String _toHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));

void main() {
  group('pbkdf2Sha256: известные векторы', () {
    test('RFC 7914: passwd, salt, c=1, 64 байта', () {
      final out = pbkdf2Sha256(_bytes('passwd'), _bytes('salt'), 1, 64);
      expect(
        _toHex(out),
        '55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc'
        '49ca9cccf179b645991664b39d77ef317c71b845b1e30bd509112041d3a19783',
      );
    });

    test('RFC 7914: Password, NaCl, c=80000, 64 байта', () {
      final out = pbkdf2Sha256(_bytes('Password'), _bytes('NaCl'), 80000, 64);
      expect(
        _toHex(out),
        '4ddcd8f60b98be21830cee5ef22701f9641a4418d04c0414aeff08876b34ab56'
        'a1d425a1225833549adb841b51c9b3176a272bdebba1d078478f62b397f33c8d',
      );
    });

    for (final v in const [
      (1, '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b'),
      (2, 'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43'),
      (
        4096,
        'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
      ),
    ]) {
      test('password, salt, c=${v.$1}, 32 байта', () {
        final out = pbkdf2Sha256(_bytes('password'), _bytes('salt'), v.$1, 32);
        expect(_toHex(out), v.$2);
      });
    }

    test('длина результата любая: короче и длиннее блока в 32 байта', () {
      final full = pbkdf2Sha256(_bytes('p'), _bytes('s'), 3, 64);
      expect(
        pbkdf2Sha256(_bytes('p'), _bytes('s'), 3, 10),
        full.sublist(0, 10),
      );
      expect(
        pbkdf2Sha256(_bytes('p'), _bytes('s'), 3, 33),
        full.sublist(0, 33),
      );
      expect(full, hasLength(64));
    });

    test('число итераций влияет на результат', () {
      expect(
        pbkdf2Sha256(_bytes('p'), _bytes('s'), 2, 32),
        isNot(pbkdf2Sha256(_bytes('p'), _bytes('s'), 3, 32)),
      );
    });

    test('меньше одной итерации и нулевая длина — ошибка аргумента', () {
      expect(
        () => pbkdf2Sha256(_bytes('p'), _bytes('s'), 0, 32),
        throwsArgumentError,
      );
      expect(
        () => pbkdf2Sha256(_bytes('p'), _bytes('s'), 1, 0),
        throwsArgumentError,
      );
    });
  });

  group('constantTimeEquals', () {
    test('равные равны, разная длина не равна', () {
      expect(constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
      expect(constantTimeEquals([], []), isTrue);
      expect(constantTimeEquals([1, 2, 3], [1, 2]), isFalse);
      expect(constantTimeEquals([1, 2], [1, 2, 3]), isFalse);
    });

    test('различие в любой позиции и в любом бите замечается', () {
      final base = List<int>.generate(32, (i) => i * 7 % 256);
      for (var i = 0; i < base.length; i++) {
        for (var bit = 0; bit < 8; bit++) {
          final other = List<int>.of(base)..[i] ^= 1 << bit;
          expect(constantTimeEquals(base, other), isFalse, reason: '$i/$bit');
        }
      }
    });
  });

  group('PinRecord: запись для Keychain', () {
    PinRecord sample({int iterations = 1000}) => PinRecord(
      iterations: iterations,
      salt: List<int>.generate(pinSaltLength, (i) => i + 1),
      hash: List<int>.generate(pinHashLength, (i) => 255 - i),
    );

    test('кодируется и разбирается обратно без потерь', () {
      final record = sample();
      final text = record.encode();
      expect(text, startsWith('pbkdf2-sha256\$1000\$'));
      expect(PinRecord.parse(text), record);
    });

    test('испорченные, чужие и неполные записи не разбираются', () {
      final good = sample().encode();
      final parts = good.split(r'$');
      expect(PinRecord.parse(null), isNull);
      expect(PinRecord.parse(''), isNull);
      expect(PinRecord.parse('garbage'), isNull);
      expect(
        PinRecord.parse(good.replaceFirst('pbkdf2-sha256', 'md5')),
        isNull,
      );
      expect(
        PinRecord.parse([parts[0], parts[1], parts[2]].join(r'$')),
        isNull,
      );
      expect(PinRecord.parse('$good\$extra'), isNull);
      expect(
        PinRecord.parse([parts[0], 'x', parts[2], parts[3]].join(r'$')),
        isNull,
      );
      expect(
        PinRecord.parse([parts[0], '0', parts[2], parts[3]].join(r'$')),
        isNull,
        reason: 'ноль итераций',
      );
      expect(
        PinRecord.parse(
          [parts[0], '${pinMaxIterations + 1}', parts[2], parts[3]].join(r'$'),
        ),
        isNull,
        reason: 'слишком много итераций',
      );
      expect(
        PinRecord.parse([parts[0], parts[1], '!!!', parts[3]].join(r'$')),
        isNull,
        reason: 'не base64',
      );
      expect(
        PinRecord.parse(
          [
            parts[0],
            parts[1],
            base64.encode([1, 2, 3]),
            parts[3],
          ].join(r'$'),
        ),
        isNull,
        reason: 'короткая соль',
      );
      expect(
        PinRecord.parse(
          [
            parts[0],
            parts[1],
            parts[2],
            base64.encode([1, 2, 3]),
          ].join(r'$'),
        ),
        isNull,
        reason: 'короткий результат',
      );
    });

    test('хеш и соль не попадают в toString', () {
      final text = sample().toString();
      expect(text, 'PinRecord(iterations: 1000)');
    });

    test('запись копирует байты: внешние правки её не меняют', () {
      final salt = List<int>.filled(pinSaltLength, 5);
      final hash = List<int>.filled(pinHashLength, 6);
      final record = PinRecord(iterations: 1, salt: salt, hash: hash);
      salt[0] = 99;
      hash[0] = 99;
      expect(record.salt[0], 5);
      expect(record.hash[0], 6);
    });
  });

  group('Pbkdf2PinHasher (настоящий, в изоляте)', () {
    test('create и verify: верный код проходит, неверный нет', () async {
      final hasher = Pbkdf2PinHasher(iterations: 50);
      final record = await hasher.create('48215');
      expect(await hasher.verify('48215', record), isTrue);
      expect(await hasher.verify('48216', record), isFalse);
      expect(await hasher.verify('', record), isFalse);
      expect(await hasher.verify('482150', record), isFalse);
    });

    test(
      'в записи число итераций, соль 16 байт и результат 32 байта',
      () async {
        final record = await Pbkdf2PinHasher(iterations: 77).create('73190');
        expect(record.iterations, 77);
        expect(record.salt, hasLength(pinSaltLength));
        expect(record.hash, hasLength(pinHashLength));
      },
    );

    test(
      'соль каждый раз новая: один и тот же код даёт разные записи',
      () async {
        final hasher = Pbkdf2PinHasher(iterations: 10);
        final salts = <String>{};
        final hashes = <String>{};
        for (var i = 0; i < 20; i++) {
          final record = await hasher.create('48215');
          salts.add(base64.encode(record.salt));
          hashes.add(base64.encode(record.hash));
        }
        expect(salts, hasLength(20));
        expect(hashes, hasLength(20));
      },
    );

    test('результат — именно PBKDF2 от кода и соли записи', () async {
      final record = await Pbkdf2PinHasher(iterations: 25).create('26047');
      expect(
        record.hash,
        pbkdf2Sha256(utf8.encode('26047'), record.salt, 25, pinHashLength),
      );
    });

    test(
      'проверка идёт со своим числом итераций записи, а не текущим',
      () async {
        final old = await Pbkdf2PinHasher(iterations: 30).create('48215');
        // хешер с другим числом итераций для новых записей всё равно проверяет старую запись правильно
        final newer = Pbkdf2PinHasher(iterations: 90);
        expect(await newer.verify('48215', old), isTrue);
        expect(await newer.verify('48216', old), isFalse);
      },
    );

    test('другая соль — другой результат для того же кода', () async {
      final hasher = Pbkdf2PinHasher(iterations: 10);
      final a = await hasher.create('48215');
      final other = PinRecord(
        iterations: a.iterations,
        salt: List<int>.filled(pinSaltLength, 1),
        hash: a.hash,
      );
      expect(await hasher.verify('48215', other), isFalse);
    });

    test('число итераций по умолчанию и пределы записи', () {
      expect(pinHashIterations, 120000);
      expect(pinSaltLength, 16);
      expect(pinHashLength, 32);
      expect(Pbkdf2PinHasher().iterations, pinHashIterations);
    });
  });
}
