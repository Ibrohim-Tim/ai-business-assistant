import 'package:app/core/format/compact_money.dart';
import 'package:flutter_test/flutter_test.dart';

// Сокращённые суммы для осей: ожидания написаны здесь, неразрывный пробел и настоящий минус заданы кодами.

const String nb = ' ';
const String minus = '−';

int rub(int v) => v * 100;

void main() {
  group('axisTicks: от 3 до 5 делений с ровным шагом 1, 2, 2,5, 5 × 10^n', () {
    bool niceStep(int step) {
      for (var p = 100; p <= 1000000000000; p *= 10) {
        if (step == p ||
            step == 2 * p ||
            step == p * 25 ~/ 10 ||
            step == 5 * p) {
          return true;
        }
      }
      return false;
    }

    test('образец 1,5–2,4 млн ₽: пять делений с шагом 0,25 млн, нижнее и верхнее с запасом', () {
      expect(axisTicks(minKopecks: rub(1500000), maxKopecks: rub(2400000)), [
        rub(1500000),
        rub(1750000),
        rub(2000000),
        rub(2250000),
        rub(2500000),
      ]);
    });

    test('любой диапазон: делений 3–5, шаг из ряда, значения внутри делений, без дублей', () {
      final bounds = [
        [0, 100],
        [100, 10000],
        [1500, 90000],
        [rub(50000), rub(120000)],
        [rub(1500000), rub(1530000)],
        [rub(2400000), rub(1500000)],
        [-rub(200000), -rub(100000)],
        [-rub(50000), rub(120000)],
        [rub(1), rub(7)],
        [rub(333333), rub(777777)],
        [0, rub(999999999)],
        [rub(990000), rub(1010000)],
        [-rub(3), rub(3)],
      ];
      for (final b in bounds) {
        for (final zero in [false, true]) {
          final ticks = axisTicks(
            minKopecks: b[0],
            maxKopecks: b[1],
            includeZero: zero,
          );
          final reason = '$b zero=$zero → $ticks';
          expect(ticks.length, inInclusiveRange(3, 5), reason: reason);
          expect(ticks.toSet().length, ticks.length, reason: reason);
          final step = ticks[1] - ticks[0];
          expect(niceStep(step), isTrue, reason: 'шаг $step: $reason');
          for (var i = 1; i < ticks.length; i++) {
            expect(ticks[i] - ticks[i - 1], step, reason: reason);
          }
          final lo = b[0] < b[1] ? b[0] : b[1];
          final hi = b[0] < b[1] ? b[1] : b[0];
          expect(ticks.first <= lo && ticks.last >= hi, isTrue, reason: reason);
          if (zero) {
            expect(ticks.first <= 0 && ticks.last >= 0, isTrue, reason: reason);
          }
        }
      }
    });

    test('берётся самый мелкий шаг, при котором делений не больше пяти', () {
      // 0…1 млн ₽: шаг 0,2 дал бы 6 делений, поэтому 0,25 млн (5 делений)
      expect(axisTicks(minKopecks: 0, maxKopecks: rub(1000000)), [
        0,
        rub(250000),
        rub(500000),
        rub(750000),
        rub(1000000),
      ]);
      // 0…0,8 млн: шаг 0,2 даёт ровно 5
      expect(axisTicks(minKopecks: 0, maxKopecks: rub(800000)), [
        0,
        rub(200000),
        rub(400000),
        rub(600000),
        rub(800000),
      ]);
    });

    test('ноль включается по требованию и не включается без него', () {
      expect(
        axisTicks(
          minKopecks: rub(50000),
          maxKopecks: rub(120000),
          includeZero: true,
        ).first,
        0,
      );
      expect(
        axisTicks(minKopecks: rub(50000), maxKopecks: rub(120000)).first,
        greaterThan(0),
      );
      expect(
        axisTicks(
          minKopecks: -rub(200000),
          maxKopecks: -rub(100000),
          includeZero: true,
        ).last,
        0,
      );
    });

    test('равные значения: диапазон раздвигается, делений 3–5', () {
      for (final v in [0, rub(1500000), rub(5), -rub(70000)]) {
        final ticks = axisTicks(minKopecks: v, maxKopecks: v);
        expect(ticks.length, inInclusiveRange(3, 5), reason: '$v → $ticks');
        expect(
          ticks.first < v && ticks.last > v,
          isTrue,
          reason: '$v → $ticks',
        );
      }
    });
  });

  group('axisScaleFor: единица и знаки по делениям оси', () {
    List<String> labels(List<int> ticks) {
      final scale = axisScaleFor(ticks);
      return [for (final t in ticks) scale.format(t)];
    }

    test('1,50 / 1,75 / 2,00 остаются в «млн ₽» с двумя знаками у всех', () {
      final ticks = [rub(1500000), rub(1750000), rub(2000000)];
      expect(axisScaleFor(ticks).unit, AxisUnit.millions);
      expect(labels(ticks), ['1,50', '1,75', '2,00']);
    });

    test('круглые деления: один знак или без знаков', () {
      expect(labels([rub(1500000), rub(2000000), rub(2500000)]), [
        '1,5',
        '2,0',
        '2,5',
      ]);
      expect(labels([0, rub(1000000), rub(2000000)]), ['0', '1', '2']);
    });

    test(
      'подписи в «млн» слились бы (1,5 и 1,5): шкала переходит на «тыс. ₽»',
      () {
        final ticks = [rub(1505000), rub(1510000), rub(1515000)];
        final scale = axisScaleFor(ticks);
        expect(scale.unit, AxisUnit.thousands);
        expect(labels(ticks), ['1\u00A0505', '1\u00A0510', '1\u00A0515']);
        expect(labels(ticks).toSet().length, 3);
      },
    );

    test('мелкий размах при больших значениях: тысячи вместо округления до миллионов', () {
      expect(
        axisScaleFor([rub(1500000), rub(1502500), rub(1505000)]).unit,
        AxisUnit.thousands,
      );
    });

    test('тысячи с дробью, когда шаг не кратен тысяче рублей', () {
      final ticks = [rub(10000), rub(10250), rub(10500)];
      final scale = axisScaleFor(ticks);
      expect(scale.unit, AxisUnit.thousands);
      expect(scale.decimals, 2);
      expect(labels(ticks), ['10,00', '10,25', '10,50']);
    });

    test(
      'малые суммы — рубли, отрицательные с настоящим минусом, нуль без знака',
      () {
        final scale = axisScaleFor([-rub(2000), 0, rub(2000)]);
        expect(scale.unit, AxisUnit.rubles);
        expect(labels([-rub(2000), 0, rub(2000)]), [
          '\u22122\u00A0000',
          '0',
          '2\u00A0000',
        ]);
        expect(labels([-rub(2000000), 0, rub(2000000)]), ['\u22122', '0', '2']);
      },
    );

    test('граница единицы: 1 000 000 ₽ — миллионы, чуть меньше — тысячи; 10 000 ₽ — тысячи, чуть меньше — рубли', () {
      expect(axisScaleFor([0, rub(1000000)]).unit, AxisUnit.millions);
      expect(axisScaleFor([0, rub(999750)]).unit, AxisUnit.thousands);
      expect(axisScaleFor([0, rub(10000)]).unit, AxisUnit.thousands);
      expect(axisScaleFor([0, rub(9500)]).unit, AxisUnit.rubles);
    });

    test('число знаков одно у всех подписей шкалы', () {
      final ticks = [0, rub(250000), rub(500000), rub(750000), rub(1000000)];
      final texts = labels(ticks);
      expect(
        texts.map((t) => t.split(',').length).toSet().length,
        1,
        reason: '$texts',
      );
    });

    test('пустой список — рубли', () {
      expect(axisScaleFor(const []).unit, AxisUnit.rubles);
    });
  });

  group('formatAxisValue: два знака после запятой', () {
    test('дробь с ведущим нулём: 1,05; 0,05; 2,00', () {
      expect(
        formatAxisValue(rub(1050000), AxisUnit.millions, decimals: 2),
        '1,05',
      );
      expect(
        formatAxisValue(rub(50000), AxisUnit.millions, decimals: 2),
        '0,05',
      );
      expect(
        formatAxisValue(rub(2000000), AxisUnit.millions, decimals: 2),
        '2,00',
      );
      expect(
        formatAxisValue(-rub(50000), AxisUnit.millions, decimals: 2),
        '\u22120,05',
      );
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

  group('axisTicks и axisScaleFor: точные примеры на границах', () {
    test('ровно три деления без добивки: 0–2 ₽ → 0, 1, 2 ₽', () {
      expect(axisTicks(minKopecks: 0, maxKopecks: rub(2)), [0, 100, 200]);
    });

    test('самый мелкий шаг — рубль (меньше рубля не делим)', () {
      expect(axisTicks(minKopecks: 0, maxKopecks: 200), [0, 100, 200]);
      expect(axisTicks(minKopecks: 10, maxKopecks: 20), [0, 100, 200]);
    });

    test(
      'равные значения раздвигаются на 100 ₽ или на десятую долю значения',
      () {
        expect(axisTicks(minKopecks: rub(1000), maxKopecks: rub(1000)), [
          rub(900),
          rub(950),
          rub(1000),
          rub(1050),
          rub(1100),
        ]);
        expect(axisTicks(minKopecks: rub(2000000), maxKopecks: rub(2000000)), [
          rub(1800000),
          rub(1900000),
          rub(2000000),
          rub(2100000),
          rub(2200000),
        ]);
      },
    );

    test('равные значения: раздвижка не уходит ниже нуля, когда ноль нужен и значение не меньше нуля', () {
      expect(axisTicks(minKopecks: 0, maxKopecks: 0, includeZero: true), [
        0,
        2500,
        5000,
        7500,
        10000,
      ]);
      expect(axisTicks(minKopecks: 0, maxKopecks: 0), [
        -10000,
        -5000,
        0,
        5000,
        10000,
      ]);
    });

    test(
      'от 100 000 ₽ до 1 млн ₽ подписи в тысячах, а не в долях миллиона',
      () {
        expect(
          axisScaleFor([0, rub(250000), rub(500000)]).unit,
          AxisUnit.thousands,
        );
        expect(axisScaleFor([0, rub(250000), rub(500000)]).decimals, 0);
      },
    );

    test('все деления отрицательные: единица по модулю', () {
      final scale = axisScaleFor([-rub(2000000), -rub(1500000), -rub(1000000)]);
      expect(scale.unit, AxisUnit.millions);
      expect(scale.decimals, 1);
      expect(scale.format(-rub(1500000)), '\u22121,5');
    });
  });
}
