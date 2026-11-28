import 'package:app/features/auth/domain/pin_rules.dart';
import 'package:flutter_test/flutter_test.dart';

// Правила кода входа. Спецификация записана отдельно от кода: ровно пять цифр; не годятся все одинаковые и строго идущие подряд
// по возрастанию или убыванию на единицу (12345, 54321, 01234, 00000). Всё остальное годится. Коды выдуманные.

void main() {
  group('формат: ровно пять цифр', () {
    test('пять цифр годятся', () {
      for (final pin in ['48215', '00001', '90210', '19283']) {
        expect(isPinFormat(pin), isTrue, reason: pin);
        expect(checkNewPin(pin), isNull, reason: pin);
      }
    });

    test('не пять символов или не цифры: notFiveDigits', () {
      for (final pin in [
        '',
        '1',
        '4821',
        '482155',
        '4821a',
        'abcde',
        '48 15',
        '4821-',
        '٤٨٢١٥', // арабско-индийские цифры не ASCII
        '４８２１５', // полноширинные цифры
        '48215\n',
        ' 4821',
      ]) {
        expect(isPinFormat(pin), isFalse, reason: pin);
        expect(checkNewPin(pin), PinProblem.notFiveDigits, reason: pin);
      }
    });

    test('длина кода — пять', () => expect(pinLength, 5));
  });

  group('все цифры одинаковые', () {
    test('00000…99999 слишком просты', () {
      for (var d = 0; d <= 9; d++) {
        final pin = '$d' * 5;
        expect(isRepeatedPin(pin), isTrue, reason: pin);
        expect(checkNewPin(pin), PinProblem.tooSimple, reason: pin);
      }
    });

    test('четыре одинаковых и одна другая годятся', () {
      for (final pin in ['11112', '21111', '11211', '00010', '99989']) {
        expect(isRepeatedPin(pin), isFalse, reason: pin);
        expect(checkNewPin(pin), isNull, reason: pin);
      }
    });
  });

  group('строго подряд по возрастанию или убыванию на единицу', () {
    test('12345, 01234, 56789 и обратные слишком просты', () {
      for (final pin in [
        '12345',
        '01234',
        '23456',
        '34567',
        '45678',
        '56789',
        '54321',
        '98765',
        '87654',
        '76543',
        '65432',
        '43210',
      ]) {
        expect(isSequentialPin(pin), isTrue, reason: pin);
        expect(checkNewPin(pin), PinProblem.tooSimple, reason: pin);
      }
    });

    test('все десять возрастающих и десять убывающих окон из пяти цифр', () {
      for (var start = 0; start <= 5; start++) {
        final up = [for (var i = 0; i < 5; i++) '${start + i}'].join();
        final down = [for (var i = 0; i < 5; i++) '${start + 4 - i}'].join();
        expect(checkNewPin(up), PinProblem.tooSimple, reason: up);
        expect(checkNewPin(down), PinProblem.tooSimple, reason: down);
      }
    });

    test('почти подряд годится: одна цифра выбивается', () {
      for (final pin in [
        '12346', // последняя не на единицу
        '12435', // перестановка
        '13345',
        '12355',
        '02345',
        '12344',
        '54320',
        '54312',
      ]) {
        expect(isSequentialPin(pin), isFalse, reason: pin);
        expect(checkNewPin(pin), isNull, reason: pin);
      }
    });

    test('шаг два и более годится: 13579, 02468, 97531', () {
      for (final pin in ['13579', '02468', '97531', '86420']) {
        expect(checkNewPin(pin), isNull, reason: pin);
      }
    });

    test('через границу цифр не считается подрядом: 89012, 90123', () {
      for (final pin in ['89012', '90123', '21098', '32109']) {
        expect(isSequentialPin(pin), isFalse, reason: pin);
        expect(checkNewPin(pin), isNull, reason: pin);
      }
    });

    test('сначала вверх, потом вниз годится: 12321', () {
      expect(checkNewPin('12321'), isNull);
      expect(checkNewPin('34543'), isNull);
    });
  });

  group('пауза и стирание', () {
    test('пять неверных подряд — пауза 30 секунд, десять — стирание', () {
      expect(pinPauseAfterFailures, 5);
      expect(pinPauseDuration, const Duration(seconds: 30));
      expect(pinWipeAfterFailures, 10);
    });
  });
}
