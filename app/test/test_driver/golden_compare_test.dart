import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../../test_driver/golden_compare.dart';

/// Тестовая картинка: шахматный узор (не пустой снимок); [blank] даёт сплошную заливку; [changed] уменьшает красный канал
/// пикселя на [delta] относительно узора.
Uint8List png(
  int w,
  int h, {
  bool blank = false,
  List<(int, int)> changed = const [],
  int delta = 100,
}) {
  int base(int x, int y) =>
      blank ? 253 : (((x ~/ 4) + (y ~/ 4)) % 2 == 0 ? 200 : 170);
  final image = img.Image(width: w, height: h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final v = base(x, y);
      image.setPixelRgba(x, y, v, v, v, 255);
    }
  }
  for (final (x, y) in changed) {
    final v = base(x, y);
    image.setPixelRgba(x, y, v - delta, v, v, 255);
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  late Directory dir;
  late String golden, diff;
  late List<String> lines;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('golden_test');
    golden = '${dir.path}/golden';
    diff = '${dir.path}/diff';
    lines = [];
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> run(
    Uint8List actual, {
    String mode = 'compare',
    double maxPercent = 0.02,
  }) => compareGolden(
    name: '01_code_empty_a1.0',
    actual: actual,
    goldenDir: golden,
    diffDir: diff,
    mode: mode,
    maxPercent: maxPercent,
    report: lines.add,
  );

  File baseline() => File('$golden/01_code_empty_a1.0.png');

  group('какие снимки сравниваются', () {
    test('только экран кода на трёх масштабах', () {
      for (final n in [
        '01_code_empty_a1.0',
        '01_code_empty_b2.0',
        '01_code_empty_cmax',
        '10_create_pin_a1.0',
        '10_create_pin_cmax',
        '11_confirm_pin_a1.0',
        '11_confirm_pin_cmax',
        '12_faceid_offer_a1.0',
        '12_faceid_offer_cmax',
        '16_chat_empty_a1.0',
        '17_chat_answer_a1.0',
      ]) {
        expect(goldenNames.hasMatch(n), isTrue, reason: n);
      }
      expect(
        goldenCount,
        11,
        reason: '3 экрана кода и 3 экрана первого входа на двух прогонах слоя 1 и 2 экрана чата в первом прогоне',
      );
      // «Обзор» меняется ежедневно (дата, «N дней просрочки»): в эталоны не входит.
      for (final n in [
        '02_overview_top_a1.0',
        '02_overview_top_b2.0',
        '02_overview_top_cmax',
        '03_overview_mid_a1.0',
        '04_overview_bottom_a1.0',
        '01_code_empty_x',
        '06_code_invalid_a1.0',
        'native_03_x',
        '01_code_empty_a1x0',
        // приветствие, клавиатура на нём, ошибка и пауза зависят от времени суток и часов, «Обзор» от даты: только для просмотра
        '02a_greeting_0.8s_a1.0',
        '13_lock_keyboard_a1.0',
        '14_pin_wrong_1_a1.0',
        '15_pin_forgot_confirm_a1.0',
        '10a_create_pin_too_simple_a1.0',
        '11a_confirm_pin_mismatch_a1.0',
        '10_create_pin_b2.0',
        '12_faceid_offer_x',
        // чат: на крупном шрифте и с днями просрочки (ответ «Кто мне должен») только для просмотра
        '16_chat_empty_b2.0',
        '16_chat_empty_cmax',
        '17_chat_answer_b2.0',
        '17_chat_answer_cmax',
        '17a_chat_receivables_a1.0',
        '16_chat_empty_a1x0',
      ]) {
        expect(goldenNames.hasMatch(n), isFalse, reason: n);
      }
    });
  });

  group('сравнение с эталоном', () {
    test('эталона нет: NEW, ничего не записано', () async {
      await run(png(20, 20));
      expect(lines.single, startsWith('NEW '));
      expect(baseline().existsSync(), isFalse);
    });

    test('update записывает эталон и сообщает UPDATED', () async {
      await run(png(20, 20), mode: 'update');
      expect(lines.single, startsWith('UPDATED '));
      expect(baseline().existsSync(), isTrue);
    });

    test('одинаковые снимки: OK', () async {
      await run(png(20, 20), mode: 'update');
      lines.clear();
      await run(png(20, 20));
      expect(lines.single, startsWith('OK '));
      expect(Directory(diff).existsSync(), isFalse);
    });

    test('отличие меньше допуска по каналу (на 12) не считается', () async {
      await run(png(20, 20), mode: 'update');
      lines.clear();
      await run(
        png(20, 20, changed: [(1, 1), (2, 2), (3, 3)], delta: 12),
        maxPercent: 0,
      );
      expect(lines.single, startsWith('OK '), reason: lines.join());
    });

    test(
      'отличий больше допуска по доле: DIFF с областью и тремя файлами',
      () async {
        await run(png(20, 20), mode: 'update');
        lines.clear();
        // 10 пикселей из 400 = 2,5% при допуске 0,02%
        await run(png(20, 20, changed: [for (var x = 0; x < 10; x++) (x, 5)]));
        expect(lines.single, startsWith('DIFF '));
        expect(lines.single, contains('10 пикселей'));
        expect(lines.single, contains('x 0..9, y 5..5'));
        for (final f in ['expected', 'actual', 'diff']) {
          expect(
            File('$diff/01_code_empty_a1.0_$f.png').existsSync(),
            isTrue,
            reason: f,
          );
        }
      },
    );

    test('отличие только по прозрачности тоже находится', () async {
      final base = img.Image(width: 16, height: 16, numChannels: 4);
      final other = img.Image(width: 16, height: 16, numChannels: 4);
      for (var y = 0; y < 16; y++) {
        for (var x = 0; x < 16; x++) {
          final v = (((x ~/ 4) + (y ~/ 4)) % 2 == 0) ? 200 : 170;
          base.setPixelRgba(x, y, v, v, v, 255);
          other.setPixelRgba(x, y, v, v, v, 100);
        }
      }
      await run(Uint8List.fromList(img.encodePng(base)), mode: 'update');
      lines.clear();
      await run(Uint8List.fromList(img.encodePng(other)));
      expect(lines.single, startsWith('DIFF '), reason: lines.join());
    });

    test('отличий в пределах допуска по доле: OK', () async {
      await run(png(100, 100), mode: 'update');
      lines.clear();
      // 1 пиксель из 10000 = 0,01% при допуске 0,02%
      await run(png(100, 100, changed: [(3, 3)]));
      expect(lines.single, startsWith('OK '), reason: lines.join());
    });

    test('другой размер: DIFF без файла diff', () async {
      await run(png(20, 20), mode: 'update');
      lines.clear();
      await run(png(20, 22));
      expect(lines.single, startsWith('DIFF '));
      expect(lines.single, contains('размер 20x22 вместо 20x20'));
      expect(File('$diff/01_code_empty_a1.0_diff.png').existsSync(), isFalse);
      expect(File('$diff/01_code_empty_a1.0_actual.png').existsSync(), isTrue);
    });

    test(
      'пустой снимок: BLANK, эталон не пишется даже в режиме update',
      () async {
        await run(png(30, 30, blank: true), mode: 'update');
        expect(lines.single, startsWith('BLANK '), reason: lines.join());
        expect(baseline().existsSync(), isFalse);
      },
    );

    test('пустой снимок против пустого эталона — не совпадение', () async {
      await baseline().create(recursive: true);
      await baseline().writeAsBytes(png(30, 30, blank: true));
      await run(png(30, 30, blank: true));
      expect(lines.single, startsWith('BLANK '), reason: lines.join());
    });

    test('пустой снимок при отсутствии эталона: BLANK, а не NEW', () async {
      await run(png(30, 30, blank: true));
      expect(lines.single, startsWith('BLANK '));
    });

    test('испорченный PNG: DIFF, не падение', () async {
      await run(png(20, 20), mode: 'update');
      lines.clear();
      await run(Uint8List.fromList([1, 2, 3]));
      expect(lines.single, startsWith('DIFF '));
    });
  });
}
