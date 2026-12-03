import 'package:app/core/format/amount_mask.dart';
import 'package:app/core/format/compact_money.dart';
import 'package:app/core/format/money.dart';
import 'package:flutter_test/flutter_test.dart';

// Маскировка сумм («Скрывать суммы»): что считается суммой, что остаётся читаемым.

const String nb = '\u00A0';

void main() {
  test('метка маскировки', () => expect(amountMaskText, '•••'));

  group('суммы заменяются', () {
    final cases = <String, String>{
      '1${nb}529${nb}482$nb₽': '•••',
      '380 000 ₽': '•••',
      '500₽': '•••',
      '1${nb}234,50$nb₽': '•••',
      '\u22121${nb}250$nb₽': '•••',
      '+60${nb}000$nb₽': '•••',
      '2,4$nbмлн$nb₽': '•••',
      '380$nbтыс.$nb₽': '•••',
      '1,53 млн ₽': '•••',
      '2 млрд ₽': '•••',
      'На счетах 1${nb}529${nb}482$nb₽, данные на 29 сентября.':
          'На счетах •••, данные на 29 сентября.',
      'Платёж 6 октября: 380${nb}000$nb₽ и 12${nb}500$nb₽.':
          'Платёж 6 октября: ••• и •••.',
      'Остаток 10${nb}000$nb₽ (\u22128%)': 'Остаток ••• (\u22128%)',
    };
    cases.forEach((input, expected) {
      test(input, () {
        expect(maskAmounts(input), expected);
        expect(containsAmount(input), isTrue);
      });
    });
  });

  group('остаётся как есть', () {
    for (final s in [
      '',
      'Сроки',
      '29 сентября 2026 года',
      '15.10.2026',
      '\u22128% к прошлому месяцу',
      '35 дней',
      'просрочено на 12 дней',
      '3 платежа',
      '1${nb}529${nb}482',
      'млн ₽',
      'тыс. ₽',
      '₽',
      'Выберите единицу: ₽',
    ]) {
      test(s.isEmpty ? '(пустая строка)' : s, () {
        expect(maskAmounts(s), s);
        expect(containsAmount(s), isFalse);
      });
    }
  });

  test('все форматы приложения маскируются целиком, цифры не остаются', () {
    for (final k in [0, 5, -5, 100, 123456, -123456, 100000000, 15000000000]) {
      final text = formatKopecks(k);
      expect(maskAmounts(text), '•••', reason: text);
      expect(maskAmounts(formatSignedKopecks(k)), '•••', reason: text);
    }
    for (final unit in AxisUnit.values) {
      for (final v in [100, 150000, 12345678901]) {
        final text = '${formatAxisValue(v, unit)}$nb${unit.label}';
        expect(maskAmounts(text), isNot(contains(RegExp(r'\d'))), reason: text);
      }
    }
  });

  test('строка без знака рубля не перебирается', () {
    final s = 'a' * 10000;
    expect(identical(maskAmounts(s), s), isTrue);
  });
}
