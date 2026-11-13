import 'dart:convert';

import 'package:app/core/format/money.dart';
import 'package:flutter_test/flutter_test.dart';

// Невидимые и похожие на ASCII знаки заданы кодами, а не литералами: в редакторе их не отличить.
final nbsp = String.fromCharCode(0xA0);
final minus = String.fromCharCode(0x2212);
final ruble = String.fromCharCode(0x20BD);

/// «1 234 567 ₽» из читаемой записи: `_` — неразрывный пробел, `-` — настоящий минус, `R` — знак рубля.
String m(String spec) =>
    spec.replaceAll('_', nbsp).replaceAll('-', minus).replaceAll('R', ruble);

void main() {
  group('целые рубли', () {
    final cases = <int, String>{
      0: '0_R',
      100: '1_R',
      99900: '999_R',
      100000: '1_000_R',
      100100: '1_001_R',
      12345600: '123_456_R',
      // 640 000 ₽ и -1 250 ₽ — примеры из format.Rubles на сервере: клиент даёт ту же запись.
      64000000: '640_000_R',
      -125000: '-1_250_R',
      123456700: '1_234_567_R',
      100000000000: '1_000_000_000_R',
    };
    cases.forEach((kopecks, spec) {
      test('$kopecks коп. → ${m(spec)}', () {
        expect(formatKopecks(kopecks), m(spec));
      });
    });
  });

  group('копейки показываются, когда они ненулевые', () {
    final cases = <int, String>{
      1: '0,01_R',
      5: '0,05_R',
      10: '0,10_R',
      50: '0,50_R',
      99: '0,99_R',
      101: '1,01_R',
      150: '1,50_R',
      123456789: '1_234_567,89_R',
      100000001: '1_000_000,01_R',
    };
    cases.forEach((kopecks, spec) {
      test('$kopecks коп. → ${m(spec)}', () {
        expect(formatKopecks(kopecks), m(spec));
      });
    });
  });

  group('отрицательные суммы', () {
    final cases = <int, String>{
      -1: '-0,01_R',
      -5: '-0,05_R',
      -50: '-0,50_R',
      -99: '-0,99_R',
      -100: '-1_R',
      -101: '-1,01_R',
      -150000: '-1_500_R',
      -123456789: '-1_234_567,89_R',
    };
    cases.forEach((kopecks, spec) {
      test('$kopecks коп. → ${m(spec)}', () {
        expect(formatKopecks(kopecks), m(spec));
      });
    });

    test('ноль без знака', () {
      expect(formatKopecks(0), m('0_R'));
      expect(formatKopecks(0).contains(minus), isFalse);
    });
  });

  group('крайние значения int64: без переполнения и потери копеек', () {
    test('максимум', () {
      expect(
        formatKopecks(9223372036854775807),
        m('92_233_720_368_547_758,07_R'),
      );
    });

    test('минимум', () {
      expect(
        formatKopecks(-9223372036854775808),
        m('-92_233_720_368_547_758,08_R'),
      );
    });
  });

  group('знаки побайтово', () {
    test('неразрывный пробел c2 a0, минус e2 88 92, рубль e2 82 bd', () {
      expect(utf8.encode(formatKopecks(-123456700)), [
        0xE2, 0x88, 0x92, // −
        0x31, // 1
        0xC2, 0xA0, // NBSP
        0x32, 0x33, 0x34, // 234
        0xC2, 0xA0, // NBSP
        0x35, 0x36, 0x37, // 567
        0xC2, 0xA0, // NBSP перед ₽
        0xE2, 0x82, 0xBD, // ₽
      ]);
    });

    test('обычного пробела и дефиса в выводе нет', () {
      for (final kopecks in [0, 99, 100000, -125000, -5, 123456789]) {
        final s = formatKopecks(kopecks);
        expect(s.contains(' '), isFalse, reason: '$kopecks: ASCII-пробел');
        expect(s.contains('-'), isFalse, reason: '$kopecks: дефис');
      }
    });
  });

  test('сумма не проходит через double: соседние значения различимы', () {
    // Для double после 2^53 соседние целые неразличимы; текст не должен их сливать.
    expect(
      formatKopecks(9007199254740993),
      isNot(formatKopecks(9007199254740992)),
    );
    expect(formatKopecks(9007199254740993), m('90_071_992_547_409,93_R'));
  });

  group('formatSignedKopecks: изменение суммы со знаком', () {
    test('плюс у роста, настоящий минус у снижения, нулю знак не ставится', () {
      expect(formatSignedKopecks(6000000), m('+60_000_R'));
      expect(formatSignedKopecks(-400000), m('-4_000_R'));
      expect(formatSignedKopecks(0), m('0_R'));
      expect(formatSignedKopecks(1), m('+0,01_R'));
      expect(formatSignedKopecks(-5), m('-0,05_R'));
    });
  });

  group('formatSignedPercentBps и formatPercentBps: целые проценты без пробела, как у сервера', () {
    test('знак, округление половины от нуля, без пробела перед %', () {
      expect(formatSignedPercentBps(3333), m('+33%'));
      expect(formatSignedPercentBps(-400), m('-4%'));
      expect(formatSignedPercentBps(1208), m('+12%'));
      expect(formatSignedPercentBps(700), m('+7%'));
      expect(formatSignedPercentBps(-300), m('-3%'));
      expect(formatSignedPercentBps(50), m('+1%'));
      expect(formatSignedPercentBps(49), m('0%'));
      expect(formatSignedPercentBps(-49), m('0%'));
      expect(formatSignedPercentBps(-50), m('-1%'));
      expect(formatSignedPercentBps(149), m('+1%'));
      expect(formatSignedPercentBps(150), m('+2%'));
      expect(formatSignedPercentBps(0), m('0%'));
      expect(formatSignedPercentBps(-10000), m('-100%'));
    });
    test('минус настоящий, пробела (в том числе неразрывного) нет', () {
      final text = formatSignedPercentBps(-300);
      expect(text.codeUnitAt(0), 0x2212);
      expect(text.contains(' '), isFalse);
      expect(text.contains(nbsp), isFalse);
      expect(formatSignedPercentBps(700).codeUnitAt(0), 0x2B);
    });
    test('доля без знака у положительных', () {
      expect(formatPercentBps(4818), m('48%'));
      expect(formatPercentBps(3860), m('39%'));
      expect(formatPercentBps(10000), m('100%'));
      expect(formatPercentBps(49), m('0%'));
      expect(formatPercentBps(50), m('1%'));
      expect(formatPercentBps(0), m('0%'));
      expect(formatPercentBps(-4818), m('-48%'));
      expect(formatPercentBps(-49), m('0%'));
    });
  });
}
