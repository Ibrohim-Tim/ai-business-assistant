import 'package:app/features/auth/domain/welcome.dart';
import 'package:flutter_test/flutter_test.dart';

// Разбор поля first_name и значение приветствия. Имена выдуманные.

void main() {
  group('parseFirstName', () {
    test('обычное имя возвращается как есть', () {
      expect(parseFirstName('Алексей'), 'Алексей');
      expect(parseFirstName('Анна-Мария'), 'Анна-Мария');
    });

    test('нет поля, null, не строка: null', () {
      expect(parseFirstName(null), isNull);
      for (final v in <Object>[
        1,
        1.5,
        true,
        <String>[],
        {'a': 1},
        0,
      ]) {
        expect(parseFirstName(v), isNull, reason: '$v');
      }
    });

    test('пустая строка и строка из одних пробелов: null', () {
      for (final v in ['', ' ', '   ', '\t', '\n', '     ']) {
        expect(parseFirstName(v), isNull, reason: v.codeUnits.toString());
      }
    });

    test('пробелы по краям обрезаются, внутренние остаются', () {
      expect(parseFirstName('  Алексей \n'), 'Алексей');
      expect(parseFirstName('Анна Мария'), 'Анна Мария');
    });

    test('обрезка до 40 рун: 40 остаётся, 41 режется до 40', () {
      final forty = 'Я' * 40;
      expect(parseFirstName(forty), forty);
      expect(parseFirstName("$forty\u042e"), forty);
      expect(parseFirstName('Я' * 200), forty);
    });

    test('обрезка считает руны, а не единицы UTF-16 и не байты', () {
      // символ вне BMP занимает две единицы UTF-16 и четыре байта UTF-8, а руна одна
      final smileys = '\u{1F600}' * 45;
      final cut = parseFirstName(smileys)!;
      expect(cut.runes.length, 40);
      expect(cut, '\u{1F600}' * 40);
      expect(parseFirstName('Zoë' * 14)!.runes.length, 40);
    });

    test('после обрезки пробел на краю не остаётся', () {
      final raw = '${'Я' * 39} ${'Ю' * 10}';
      final cut = parseFirstName(raw)!;
      expect(cut, 'Я' * 39);
      expect(cut.runes.length, lessThanOrEqualTo(40));
    });
  });

  group('Welcome', () {
    test('hasName: есть имя или нет', () {
      expect(const Welcome('Алексей').hasName, isTrue);
      expect(const Welcome(null).hasName, isFalse);
    });

    test('toString не содержит имени', () {
      expect(const Welcome('Секретоимя').toString(), isNot(contains('Секрет')));
      expect(const Welcome('Секретоимя').toString(), 'Welcome(named: true)');
      expect(const Welcome(null).toString(), 'Welcome(named: false)');
    });

    test('нет == и hashCode по имени: два приветствия не равны, props нет', () {
      expect(const Welcome('Алексей') == const Welcome('Алексей'), isTrue);
      // const-экземпляры одного значения совпадают (канонизация), а разные объекты по значению не сравниваются
      final a = Welcome('Алексей'.toString());
      final b = Welcome('Алексей'.toString());
      expect(identical(a, b), isFalse);
      expect(a == b, isFalse);
    });
  });
}
