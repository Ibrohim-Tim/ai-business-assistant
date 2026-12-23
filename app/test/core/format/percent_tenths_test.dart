import 'package:app/core/format/money.dart';
import 'package:flutter_test/flutter_test.dart';

final minus = String.fromCharCode(0x2212);

void main() {
  group('формат процента с одним знаком из сотых долей процента', () {
    final cases = <int, String>{
      0: '0,0%',
      1: '0,0%', // 0,01% округляется до 0,0%
      4: '0,0%',
      5: '0,1%', // половина десятой от нуля вверх
      6: '0,1%',
      9: '0,1%',
      10: '0,1%',
      14: '0,1%',
      15: '0,2%',
      5667: '56,7%',
      5000: '50,0%',
      13077: '130,8%',
      10000: '100,0%',
      99999: '1000,0%',
    };
    cases.forEach((bps, want) {
      test('$bps б. п. → $want', () {
        expect(formatPercentTenthsBps(bps), want);
      });
    });
  });

  group('отрицательные значения с настоящим минусом', () {
    test('минус ставится, когда округлённое значение не нулевое', () {
      expect(formatPercentTenthsBps(-250), '${minus}2,5%');
      expect(formatPercentTenthsBps(-5), '${minus}0,1%');
      expect(formatPercentTenthsBps(-15), '${minus}0,2%');
      expect(formatPercentTenthsBps(-10000), '${minus}100,0%');
    });
    test('нулевое после округления без знака', () {
      expect(formatPercentTenthsBps(-1), '0,0%');
      expect(formatPercentTenthsBps(-4), '0,0%');
    });
    test('знак минуса — U+2212, не дефис', () {
      final s = formatPercentTenthsBps(-250);
      expect(s.codeUnitAt(0), 0x2212);
      expect(s.contains('-'), isFalse);
    });
  });
}
