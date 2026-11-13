import 'package:app/core/format/compact_money.dart';
import 'package:flutter_test/flutter_test.dart';

// Сокращённые суммы для осей: ожидания написаны здесь, неразрывный пробел и настоящий минус заданы кодами.

const String nb = ' ';
const String minus = '−';

int rub(int v) => v * 100;

void main() {
  group('axisUnitFor: единица по самому большому по модулю значению', () {
    test('границы: 9 999,99 ₽ — рубли, 10 000 ₽ — тысячи', () {
      expect(axisUnitFor([999999]), AxisUnit.rubles);
      expect(axisUnitFor([1000000]), AxisUnit.thousands);
    });
    test('границы: 999 999,99 ₽ — тысячи, 1 000 000 ₽ — миллионы', () {
      expect(axisUnitFor([99999999]), AxisUnit.thousands);
      expect(axisUnitFor([100000000]), AxisUnit.millions);
    });
    test('минус не мешает: берётся модуль', () {
      expect(axisUnitFor([-rub(2000000), rub(5)]), AxisUnit.millions);
      expect(axisUnitFor([-rub(20000)]), AxisUnit.thousands);
    });
    test('пусто и нули — рубли', () {
      expect(axisUnitFor(const []), AxisUnit.rubles);
      expect(axisUnitFor([0, 0]), AxisUnit.rubles);
    });
    test('подписи единиц', () {
      expect(AxisUnit.rubles.label, '₽');
      expect(AxisUnit.thousands.label, 'тыс.$nb₽');
      expect(AxisUnit.millions.label, 'млн$nb₽');
    });
  });

  group('axisIsTruncated: ось усечена, если нуля на ней нет', () {
    test(
      'все деления выше нуля — усечена (граница: нижнее деление 1 копейка)',
      () {
        expect(axisIsTruncated([1, 100]), isTrue);
        expect(
          axisIsTruncated([rub(1500000), rub(2000000), rub(2500000)]),
          isTrue,
        );
      },
    );
    test('нижнее деление ровно ноль — ось с нуля', () {
      expect(axisIsTruncated([0, rub(50000)]), isFalse);
    });
    test(
      'все деления ниже нуля — усечена (граница: верхнее деление −1 копейка)',
      () {
        expect(axisIsTruncated([-100, -1]), isTrue);
        expect(axisIsTruncated([-rub(200000), -rub(100000)]), isTrue);
      },
    );
    test('верхнее деление ровно ноль — ось содержит ноль', () {
      expect(axisIsTruncated([-rub(200000), 0]), isFalse);
    });
    test('ось через ноль — не усечена', () {
      expect(axisIsTruncated([-rub(100000), 0, rub(100000)]), isFalse);
      expect(axisIsTruncated([-1, 1]), isFalse);
    });
    test('одно деление и пустой список', () {
      expect(axisIsTruncated([0]), isFalse);
      expect(axisIsTruncated([5]), isTrue);
      expect(axisIsTruncated([-5]), isTrue);
      expect(axisIsTruncated(const []), isFalse);
    });
  });

  group('axisTickText: подпись деления оси Y', () {
    test('миллионы — один знак, даже у круглого числа: 1,5 / 2,0', () {
      expect(axisTickText(rub(1500000), AxisUnit.millions), '1,5');
      expect(axisTickText(rub(2000000), AxisUnit.millions), '2,0');
    });
    test('тысячи и рубли — целые, отрицательные с настоящим минусом', () {
      expect(axisTickText(rub(380000), AxisUnit.thousands), '380');
      expect(axisTickText(rub(950), AxisUnit.rubles), '950');
      expect(axisTickText(-rub(1500000), AxisUnit.millions), '\u22121,5');
      expect(axisTickText(-rub(380000), AxisUnit.thousands), '\u2212380');
    });
    test('ноль без знака', () {
      expect(axisTickText(0, AxisUnit.millions), '0,0');
      expect(axisTickText(0, AxisUnit.thousands), '0');
    });
    test('единица и подпись согласованы: деление 1 000 000 ₽ при единице «тыс. ₽» — «1 000»', () {
      expect(axisTickText(rub(1000000), AxisUnit.thousands), '1${nb}000');
    });
  });

  group('formatAxisValue', () {
    test('миллионы с одним знаком: 1,5 / 2,0 / 0,5', () {
      expect(
        formatAxisValue(rub(1500000), AxisUnit.millions, decimals: 1),
        '1,5',
      );
      expect(
        formatAxisValue(rub(2000000), AxisUnit.millions, decimals: 1),
        '2,0',
      );
      expect(
        formatAxisValue(rub(500000), AxisUnit.millions, decimals: 1),
        '0,5',
      );
    });
    test('тысячи без знаков: 380, 1${nb}080', () {
      expect(formatAxisValue(rub(380000), AxisUnit.thousands), '380');
      expect(formatAxisValue(rub(1080000), AxisUnit.thousands), '1${nb}080');
    });
    test('рубли с разрядами: 4${nb}500', () {
      expect(formatAxisValue(rub(4500), AxisUnit.rubles), '4${nb}500');
      expect(formatAxisValue(rub(950), AxisUnit.rubles), '950');
    });
    test('округление половин от нуля: 449,5 тыс. → 450, −449,5 → −450', () {
      expect(formatAxisValue(rub(449500), AxisUnit.thousands), '450');
      expect(formatAxisValue(-rub(449500), AxisUnit.thousands), '${minus}450');
      expect(formatAxisValue(rub(449499), AxisUnit.thousands), '449');
    });
    test('миллионы: 1,25 → 1,3 (половина вверх), 1,24 → 1,2', () {
      expect(
        formatAxisValue(rub(1250000), AxisUnit.millions, decimals: 1),
        '1,3',
      );
      expect(
        formatAxisValue(rub(1240000), AxisUnit.millions, decimals: 1),
        '1,2',
      );
    });
    test('настоящий минус; нулевое после округления без минуса', () {
      expect(
        formatAxisValue(-rub(1500000), AxisUnit.millions, decimals: 1),
        '${minus}1,5',
      );
      expect(formatAxisValue(-rub(100), AxisUnit.thousands), '0');
      expect(formatAxisValue(-rub(600), AxisUnit.thousands), '${minus}1');
      expect(formatAxisValue(0, AxisUnit.millions, decimals: 1), '0,0');
    });
    test('минус — U+2212, неразрывный пробел — U+00A0 (по кодам)', () {
      expect(
        formatAxisValue(-rub(1500), AxisUnit.rubles).codeUnits.first,
        0x2212,
      );
      expect(formatAxisValue(rub(1500), AxisUnit.rubles).codeUnits[1], 0xA0);
    });
  });

  group('formatCompactKopecks', () {
    test('единица выбирается по самому значению', () {
      expect(formatCompactKopecks(rub(950)), '950$nb₽');
      expect(formatCompactKopecks(rub(449000)), '449$nbтыс.$nb₽');
      expect(formatCompactKopecks(rub(1500000)), '1,5$nbмлн$nb₽');
      expect(formatCompactKopecks(rub(2000000)), '2$nbмлн$nb₽');
      expect(formatCompactKopecks(-rub(1500000)), '${minus}1,5$nbмлн$nb₽');
    });
  });

  group('niceTicks', () {
    test('круглые деления вокруг диапазона, по возрастанию', () {
      final t = niceTicks(
        minKopecks: rub(1500000),
        maxKopecks: rub(2400000),
        target: 3,
      );
      expect(t.first <= rub(1500000), isTrue);
      expect(t.last >= rub(2400000), isTrue);
      for (var i = 1; i < t.length; i++) {
        expect(t[i] > t[i - 1], isTrue);
      }
      final steps = {for (var i = 1; i < t.length; i++) t[i] - t[i - 1]};
      expect(steps.length, 1, reason: 'шаг постоянный');
    });
    test('точный пример: 1,5…2,4 млн ₽ при 3 делениях — шаг 500 тыс.', () {
      expect(
        niceTicks(
          minKopecks: rub(1500000),
          maxKopecks: rub(2400000),
          target: 3,
        ),
        [rub(1500000), rub(2000000), rub(2500000)],
      );
    });
    test('includeZero: нулевая линия в диапазоне, даже если все значения положительны', () {
      final t = niceTicks(
        minKopecks: rub(90000),
        maxKopecks: rub(380000),
        target: 3,
        includeZero: true,
      );
      expect(t.first, 0);
      expect(t.last >= rub(380000), isTrue);
    });
    test(
      'includeZero у отрицательных значений: диапазон доходит до нуля сверху',
      () {
        final t = niceTicks(
          minKopecks: -rub(300),
          maxKopecks: -rub(100),
          target: 2,
          includeZero: true,
        );
        expect(t.last, 0);
        expect(t.first <= -rub(300), isTrue);
      },
    );
    test('все значения равны: диапазон раздвигается, деления есть', () {
      final t = niceTicks(minKopecks: rub(1500000), maxKopecks: rub(1500000));
      expect(t.length >= 2, isTrue);
      expect(t.first < rub(1500000), isTrue);
      expect(t.last > rub(1500000), isTrue);
    });
    test('равные нули с includeZero: нулевая ось остаётся нулём', () {
      final t = niceTicks(minKopecks: 0, maxKopecks: 0, includeZero: true);
      expect(t.first, 0);
      expect(t.length >= 2, isTrue);
    });
    test('отрицательные значения: ряд через ноль', () {
      final t = niceTicks(
        minKopecks: -rub(500),
        maxKopecks: rub(700),
        target: 4,
      );
      expect(t.first <= -rub(500), isTrue);
      expect(t.last >= rub(700), isTrue);
      expect(t.contains(0), isTrue);
    });
    test('маленькие суммы: шаг не меньше рубля', () {
      final t = niceTicks(minKopecks: 100, maxKopecks: 300, target: 10);
      for (var i = 1; i < t.length; i++) {
        expect(t[i] - t[i - 1] >= 100, isTrue);
      }
    });
    test('перевёрнутые границы не ломают расчёт', () {
      expect(
        niceTicks(
          minKopecks: rub(2400000),
          maxKopecks: rub(1500000),
          target: 3,
        ),
        niceTicks(
          minKopecks: rub(1500000),
          maxKopecks: rub(2400000),
          target: 3,
        ),
      );
    });
    test('target меньше единицы не ломает расчёт (деление на ноль)', () {
      expect(
        niceTicks(minKopecks: 0, maxKopecks: rub(100), target: 0),
        isNotEmpty,
      );
      expect(
        niceTicks(minKopecks: 0, maxKopecks: rub(100), target: -3),
        isNotEmpty,
      );
    });
    test(
      'шаг ровно равен расчётному: 0…400 ₽ при четырёх делениях — через 100 ₽',
      () {
        expect(niceTicks(minKopecks: 0, maxKopecks: rub(400), target: 4), [
          0,
          rub(100),
          rub(200),
          rub(300),
          rub(400),
        ]);
        expect(niceTicks(minKopecks: 0, maxKopecks: rub(2000000), target: 4), [
          0,
          rub(500000),
          rub(1000000),
          rub(1500000),
          rub(2000000),
        ]);
      },
    );
    test(
      'все значения равны: запас — десятая часть значения, но не меньше 100 ₽',
      () {
        // 1 500 000 ₽: запас 150 000 ₽, диапазон 1 350 000…1 650 000 ₽
        expect(niceTicks(minKopecks: rub(1500000), maxKopecks: rub(1500000)), [
          rub(1300000),
          rub(1400000),
          rub(1500000),
          rub(1600000),
          rub(1700000),
        ]);
        // 500 ₽: запас 100 ₽ (десятая часть 50 ₽ меньше минимума)
        final small = niceTicks(minKopecks: rub(500), maxKopecks: rub(500));
        expect(small.first, lessThanOrEqualTo(rub(400)));
        expect(small.last, greaterThanOrEqualTo(rub(600)));
      },
    );
    test('деления шагом 2,5 × 10^k (с 10 ₽)', () {
      final t = niceTicks(minKopecks: 0, maxKopecks: rub(100), target: 4);
      expect(t, [0, rub(25), rub(50), rub(75), rub(100)]);
    });
  });
}
