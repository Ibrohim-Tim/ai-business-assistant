import 'dart:io';

import 'package:app/features/auth/domain/activation_code.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TextEditingValue typed(String text, [int? cursor]) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: cursor ?? text.length),
);

TextEditingValue format(String text, {String old = '', int? cursor}) =>
    ActivationCodeFormatter().formatEditUpdate(typed(old), typed(text, cursor));

void main() {
  group('алфавит', () {
    test('совпадает с эталоном: 32 знака без 0, 1, I, O', () {
      // Эталон записан отдельно от кода, чтобы потерянный знак не прошёл незамеченным.
      expect(activationCodeAlphabet, '23456789ABCDEFGHJKLMNPQRSTUVWXYZ');
      expect(activationCodeAlphabet.length, 32);
      for (final bad in ['0', '1', 'I', 'O']) {
        expect(activationCodeAlphabet.contains(bad), isFalse);
      }
      expect(activationCodeLength, 12);
    });

    test('совпадает с серверным, если исходники сервера рядом', () {
      final file = File('../backend/internal/security/tokens.go');
      if (!file.existsSync()) {
        markTestSkipped('исходников сервера рядом нет');
        return;
      }
      expect(
        file.readAsStringSync(),
        contains('const codeAlphabet = "$activationCodeAlphabet"'),
      );
    });
  });

  group('normalizeActivationCode', () {
    test('убирает дефисы и переводит латинские буквы в верхний регистр', () {
      expect(normalizeActivationCode('abcd-efgh-jklm'), 'ABCDEFGHJKLM');
      expect(normalizeActivationCode('AbCd-2345-xYz9'), 'ABCD2345XYZ9');
    });

    test('убирает пробелы, табуляцию и переводы строк', () {
      expect(normalizeActivationCode(' abcd  efgh\tjklm\n'), 'ABCDEFGHJKLM');
      expect(normalizeActivationCode('abcd\r\nefgh\r\njklm'), 'ABCDEFGHJKLM');
      expect(
        normalizeActivationCode('abcd\u00A0efgh\u2003jklm'),
        'ABCDEFGHJKLM',
      );
    });

    test('убирает типографские дефисы мессенджеров', () {
      for (final dash in [
        '\u2010',
        '\u2011',
        '\u2012',
        '\u2013',
        '\u2014',
        '\u2212',
      ]) {
        expect(
          normalizeActivationCode('abcd${dash}efgh${dash}jklm'),
          'ABCDEFGHJKLM',
          reason: dash.codeUnitAt(0).toRadixString(16),
        );
      }
    });

    test('убирает невидимые знаки', () {
      expect(
        normalizeActivationCode('ab\u200Bcd\uFEFF-efgh\u202E-jklm'),
        'ABCDEFGHJKLM',
      );
    });

    test('«ſ» и «ı» не превращаются в S и I', () {
      expect(normalizeActivationCode('ſ'), 'ſ');
      expect(normalizeActivationCode('ı'), 'ı');
      expect(normalizeActivationCode('abcſ'), 'ABCſ');
      expect(normalizeActivationCode('ſ'), isNot('S'));
      expect(normalizeActivationCode('ı'), isNot('I'));
    });

    test('прочие не-ASCII знаки остаются как есть, регистр не меняется', () {
      expect(normalizeActivationCode('абвг'), 'абвг');
      expect(normalizeActivationCode('ß'), 'ß');
      expect(normalizeActivationCode('é'), 'é');
      expect(normalizeActivationCode('😀'), '😀');
    });

    test('цифры и пустая строка', () {
      expect(normalizeActivationCode('2345'), '2345');
      expect(normalizeActivationCode(''), '');
      expect(normalizeActivationCode(' - \n '), '');
    });

    test('границы диапазона a–z: перед a и после z регистр не трогается', () {
      expect(normalizeActivationCode('`'), '`'); // 0x60
      expect(normalizeActivationCode('{'), '{'); // 0x7B
      expect(normalizeActivationCode('a'), 'A');
      expect(normalizeActivationCode('z'), 'Z');
    });
  });

  group('formatActivationCode', () {
    test('группы по четыре знака', () {
      expect(formatActivationCode(''), '');
      expect(formatActivationCode('A'), 'A');
      expect(formatActivationCode('ABCD'), 'ABCD');
      expect(formatActivationCode('ABCDE'), 'ABCD-E');
      expect(formatActivationCode('ABCDEFGH'), 'ABCD-EFGH');
      expect(formatActivationCode('ABCDEFGHJ'), 'ABCD-EFGH-J');
      expect(formatActivationCode('ABCDEFGHJKLM'), 'ABCD-EFGH-JKLM');
    });

    test('обрезает до 12 знаков', () {
      expect(formatActivationCode('ABCDEFGHJKLMN'), 'ABCD-EFGH-JKLM');
      expect(formatActivationCode('A' * 50), 'AAAA-AAAA-AAAA');
    });

    test('считает символы, а не кодовые единицы: эмодзи не разрезается', () {
      expect(formatActivationCode('😀' * 12), '😀😀😀😀-😀😀😀😀-😀😀😀😀');
      expect(formatActivationCode('😀' * 13), '😀😀😀😀-😀😀😀😀-😀😀😀😀');
    });
  });

  group('isValidActivationCode', () {
    test('ровно 12 знаков алфавита', () {
      expect(isValidActivationCode('ABCDEFGHJKLM'), isTrue);
      expect(isValidActivationCode('234567892345'), isTrue);
      expect(isValidActivationCode('NPQRSTUVWXYZ'), isTrue);
    });

    test('длина не 12', () {
      expect(isValidActivationCode(''), isFalse);
      expect(isValidActivationCode('ABCDEFGHJKL'), isFalse);
      expect(isValidActivationCode('ABCDEFGHJKLMN'), isFalse);
    });

    test('знаки вне алфавита', () {
      for (final bad in [
        '0',
        '1',
        'I',
        'O',
        'a',
        '-',
        ' ',
        'ſ',
        'ı',
        'Я',
        '😀',
      ]) {
        expect(isValidActivationCode('ABCDEFGHJKL$bad'), isFalse, reason: bad);
        expect(
          isValidActivationCode('${bad}BCDEFGHJKLM'),
          isFalse,
          reason: bad,
        );
      }
    });

    test(
      'код с дефисами сам по себе не валиден: проверяется нормализованный',
      () {
        expect(isValidActivationCode('ABCD-EFGH-JKLM'), isFalse);
      },
    );

    test('каждый знак алфавита принимается', () {
      for (final ch in activationCodeAlphabet.split('')) {
        expect(isValidActivationCode(ch * 12), isTrue, reason: ch);
      }
    });
  });

  group('ActivationCodeFormatter', () {
    test('набор по одному знаку расставляет дефисы', () {
      var text = '';
      final seen = <String>[];
      for (final ch in 'abcdefghjklm'.split('')) {
        final v = format(text + ch, old: text);
        text = v.text;
        seen.add(text);
      }
      expect(seen, [
        'A',
        'AB',
        'ABC',
        'ABCD',
        'ABCD-E',
        'ABCD-EF',
        'ABCD-EFG',
        'ABCD-EFGH',
        'ABCD-EFGH-J',
        'ABCD-EFGH-JK',
        'ABCD-EFGH-JKL',
        'ABCD-EFGH-JKLM',
      ]);
    });

    test('вставка с дефисами, пробелами и переводами строк проходит ту же нормализацию', () {
      expect(format('abcd-efgh-jklm').text, 'ABCD-EFGH-JKLM');
      expect(format('abcd efgh jklm').text, 'ABCD-EFGH-JKLM');
      expect(format('  abcd\nefgh\r\njklm  ').text, 'ABCD-EFGH-JKLM');
      expect(format('abcdefghjklm').text, 'ABCD-EFGH-JKLM');
      expect(format('abcd\u2013efgh\u2013jklm').text, 'ABCD-EFGH-JKLM');
    });

    test('вставка лишнего обрезается до 12 знаков', () {
      expect(format('abcd-efgh-jklm-nnnn').text, 'ABCD-EFGH-JKLM');
      expect(format('abcdefghjklmnpqrstuv').text, 'ABCD-EFGH-JKLM');
    });

    test('«ſ» и «ı» остаются видимыми и кнопку не включают', () {
      final v = format('abcdefghjklſ');
      expect(v.text, 'ABCD-EFGH-JKLſ');
      expect(isValidActivationCode(normalizeActivationCode(v.text)), isFalse);
      expect(format('ı').text, 'ı');
    });

    test('не-ASCII знаки остаются в поле', () {
      expect(format('абвг').text, 'абвг');
    });

    test('удаление знака после дефиса не оставляет висячий дефис', () {
      expect(format('ABCD-', old: 'ABCD-E').text, 'ABCD');
      expect(format('ABCD-EFGH-', old: 'ABCD-EFGH-J').text, 'ABCD-EFGH');
    });

    test('пустой ввод даёт пустое поле', () {
      final v = format('', old: 'ABCD');
      expect(v.text, '');
      expect(v.selection.baseOffset, 0);
    });

    group('курсор', () {
      test('в конце текста остаётся в конце', () {
        expect(format('abcde').selection.baseOffset, 6);
        expect(format('abcd').selection.baseOffset, 4);
        expect(format('abcdefghjklm').selection.baseOffset, 14);
      });

      test('вставка в середину сохраняет позицию относительно знаков', () {
        final v = format('ABXCD-EFGH', old: 'ABCD-EFGH', cursor: 3);
        expect(v.text, 'ABXC-DEFG-H');
        expect(v.selection.baseOffset, 3);
      });

      test('курсор после четвёртого знака стоит перед дефисом', () {
        final v = format('abcdXefgh', old: 'abcdefgh', cursor: 5);
        expect(v.text, 'ABCD-XEFG-H');
        expect(v.selection.baseOffset, 6);
      });

      test('без выделения (-1) курсор в конце', () {
        final v = ActivationCodeFormatter().formatEditUpdate(
          typed(''),
          const TextEditingValue(text: 'abcde'),
        );
        expect(v.selection.baseOffset, 6);
      });

      test('курсор не выходит за пределы текста', () {
        final v = format('abcdefghjklmnpq', cursor: 15);
        expect(v.selection.baseOffset, v.text.length);
      });
    });
  });
}
