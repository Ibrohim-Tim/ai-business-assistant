import 'package:app/features/overview/ui/count_up.dart';
import 'package:flutter/animation.dart' show Curves;
import 'package:flutter_test/flutter_test.dart';

// Набор цифр: последний кадр равен строке сервера побайтно, промежуточные сохраняют знак, разряды, запятую и суффикс. Спецсимволы
// заданы эскейпами (неразрывный пробел U+00A0, настоящий минус U+2212, знак рубля U+20BD).

const String _nb = ' ';
const String _minus = '−';
const String _rub = '₽';

void main() {
  group('последний кадр равен строке сервера побайтно', () {
    for (final s in <String>[
      '1${_nb}234${_nb}567 $_rub',
      '2,4 млн $_rub',
      '${_minus}15 %',
      '+12,5 %',
      '950$_nb$_rub',
      '12 дн.',
      '0 $_rub',
      '1${_nb}000$_nb$_rub',
    ]) {
      test(
        s.runes
            .map(
              (r) => r > 127
                  ? '\\u${r.toRadixString(16)}'
                  : String.fromCharCode(r),
            )
            .join(),
        () {
          expect(countUpText(s, 1).codeUnits, s.codeUnits);
          expect(countUpText(s, 1.5).codeUnits, s.codeUnits);
        },
      );
    }
  });

  group('промежуточные кадры', () {
    test(
      'на нуле число нулевое с теми же знаками после запятой и суффиксом',
      () {
        expect(countUpText('2,4 млн $_rub', 0), '0,0 млн $_rub');
        expect(countUpText('1${_nb}234 $_rub', 0), '0 $_rub');
        expect(countUpText('${_minus}15 %', 0), '${_minus}0 %');
        expect(countUpText('+12,5 %', 0), '+0,0 %');
      },
    );

    test('число растёт и не обгоняет итог', () {
      var prev = -1.0;
      for (var i = 0; i <= 20; i++) {
        final t = countUpText('1${_nb}234${_nb}567 $_rub', i / 20);
        final digits = double.parse(t.replaceAll(RegExp('[^0-9]'), ''));
        expect(digits, greaterThanOrEqualTo(prev));
        expect(digits, lessThanOrEqualTo(1234567));
        prev = digits;
      }
    });

    test('разряды разделены тем же неразрывным пробелом', () {
      final t = countUpText('1${_nb}234${_nb}567 $_rub', 0.5);
      expect(t, contains(_nb));
      expect(t, isNot(contains('  ')));
      expect(t.endsWith(' $_rub'), isTrue);
    });

    test('знаки после запятой остаются, запятая не точка', () {
      final t = countUpText('2,4 млн $_rub', 0.5);
      expect(RegExp(r'^\d,\d млн ').hasMatch(t), isTrue, reason: t);
    });

    test('число в середине строки: префикс и суффикс сохранены', () {
      final t = countUpText('Остаток 1${_nb}500 $_rub сегодня', 0.5);
      expect(t.startsWith('Остаток '), isTrue);
      expect(t.endsWith(' $_rub сегодня'), isTrue);
    });
  });

  group('неразбираемая строка', () {
    test('показывается как есть с первого кадра', () {
      for (final s in ['—', 'нет данных', '', _rub]) {
        for (final p in [0.0, 0.3, 1.0]) {
          expect(countUpText(s, p), s);
        }
      }
      expect(CountUpTemplate.parse('нет данных'), isNull);
    });
  });

  group('точные кадры', () {
    test(
      'середина (0,5): замедление по кубической кривой, округление вниз',
      () {
        final eased = Curves.easeOutCubic.transform(0.5);
        final million = (eased * 1000000).floor();
        final head = million ~/ 1000;
        final tail = (million % 1000).toString().padLeft(3, '0');
        expect(
          countUpText('1${_nb}000${_nb}000 $_rub', 0.5),
          '$head$_nb$tail $_rub',
        );
        final tenths = (eased * 24).floor();
        expect(
          countUpText('2,4 млн $_rub', 0.5),
          '${tenths ~/ 10},${tenths % 10} млн $_rub',
        );
      },
    );

    test('строка, которую форматирование исказило бы, на последнем кадре остаётся как есть', () {
      expect(countUpText('007 $_rub', 1), '007 $_rub');
      expect(countUpText('007 $_rub', 0.999) != '007 $_rub', isTrue);
    });

    test(
      'разряды определяются по исходной строке: без пробелов их нет и в кадрах',
      () {
        final t = countUpText('12345 $_rub', 0.9);
        expect(
          t.contains(_nb) || t.contains(' ') && RegExp(r'\d \d').hasMatch(t),
          isFalse,
        );
      },
    );
  });

  group('граничные кадры', () {
    // кадр, на котором дробная часть 100 × easeOutCubic ≥ 0,5: округление и отбрасывание дают разные целые
    double roundingFrame() {
      for (var p = 0.05; p < 1; p += 0.01) {
        final v = 100 * Curves.easeOutCubic.transform(p);
        if (v - v.floor() >= 0.5 && v - v.floor() < 0.95) return p;
      }
      throw StateError('кадр не найден');
    }

    test('число отбрасывается вниз, а не округляется', () {
      final p = roundingFrame();
      final v = 100 * Curves.easeOutCubic.transform(p);
      expect(v.round(), isNot(v.floor()));
      expect(countUpText('100 $_rub', p), '${v.floor()} $_rub');
    });

    test('точка как десятичный знак сохраняется, запятая остаётся запятой', () {
      final eased = Curves.easeOutCubic.transform(0.2);
      final cents = (1250 * eased).floor();
      final text =
          '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';
      expect(countUpText('12.50 $_rub', 0.2), '$text $_rub');
      expect(
        countUpText('12,50 $_rub', 0.2),
        '${text.replaceAll('.', ',')} $_rub',
      );
    });

    test('прогресс меньше нуля и больше единицы не выходит за границы', () {
      expect(countUpText('100 $_rub', -0.5), '0 $_rub');
      expect(countUpText('100 $_rub', 0), '0 $_rub');
      expect(countUpText('100 $_rub', 1.5), '100 $_rub');
    });
  });

  group('переход между значениями (8Л)', () {
    test(
      'границы: 0 — прежняя строка, 1 и больше — новая, одинаковые не меняются',
      () {
        expect(
          CountUpTemplate.between('855 $_rub', '920 $_rub', 0),
          '855 $_rub',
        );
        expect(
          CountUpTemplate.between('855 $_rub', '920 $_rub', 1),
          '920 $_rub',
        );
        expect(
          CountUpTemplate.between('855 $_rub', '920 $_rub', 2),
          '920 $_rub',
        );
        expect(CountUpTemplate.between('5 дн.', '5 дн.', 0.5), '5 дн.');
      },
    );

    test('середина: число между прежним и новым, оформление новой строки', () {
      final mid = CountUpTemplate.between(
        '1${_nb}000${_nb}000 $_rub',
        '1${_nb}500${_nb}000 $_rub',
        0.5,
      );
      expect(mid.endsWith(' $_rub'), isTrue);
      final n = int.parse(mid.replaceAll(RegExp('[^0-9]'), ''));
      expect(n, inInclusiveRange(1000000, 1500000));
      expect(mid, contains(_nb));
    });

    test('число идёт монотонно вверх и вниз', () {
      int at(String a, String b, double t) => int.parse(
        CountUpTemplate.between(a, b, t).replaceAll(RegExp('[^0-9]'), ''),
      );
      var last = -1;
      for (var i = 0; i <= 10; i++) {
        final v = at('100 $_rub', '900 $_rub', i / 10);
        expect(v, greaterThanOrEqualTo(last));
        last = v;
      }
      last = 1 << 30;
      for (var i = 0; i <= 10; i++) {
        final v = at('900 $_rub', '100 $_rub', i / 10);
        expect(v, lessThanOrEqualTo(last));
        last = v;
      }
    });

    test(
      'другой суффикс или не число: без промежуточных чисел, смена на половине',
      () {
        expect(CountUpTemplate.between('5 дней', '1 день', 0.4), '5 дней');
        expect(CountUpTemplate.between('5 дней', '1 день', 0.6), '1 день');
        expect(
          CountUpTemplate.between('нет данных', '12 $_rub', 0.2),
          'нет данных',
        );
        expect(
          CountUpTemplate.between('нет данных', '12 $_rub', 0.8),
          '12 $_rub',
        );
      },
    );
  });
}
