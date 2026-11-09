import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../../test_driver/blank_check.dart';
import '../../test_driver/golden_compare.dart';

Uint8List filled(
  int w,
  int h,
  int channels, {
  int r = 253,
  int g = 253,
  int b = 253,
  List<(int, int)> others = const [],
}) {
  final image = img.Image(width: w, height: h, numChannels: channels);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      image.setPixelRgba(x, y, r, g, b, 255);
    }
  }
  for (final (x, y) in others) {
    image.setPixelRgba(x, y, 10, 20, 30, 255);
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('dominantColor и порог пустоты', () {
    test('одноцветный буфер: доля 1, цвет возвращается', () {
      final rgba = Uint8List.fromList([
        for (var i = 0; i < 16 * 16; i++) ...[253, 253, 253, 255],
      ]);
      final d = dominantColor(rgba, 16, 16, stride: 1);
      expect(d.share, 1.0);
      expect(hexColor(d.color), '#FDFDFD');
    });

    test('половина пикселей другого цвета: доля 0,5, не пусто', () {
      final rgba = Uint8List(10 * 10 * 4);
      for (var i = 0; i < 100; i++) {
        final v = i < 50 ? 0 : 255;
        rgba.setRange(i * 4, i * 4 + 4, [v, v, v, 255]);
      }
      expect(dominantColor(rgba, 10, 10, stride: 1).share, 0.5);
      expect(isBlankShare(0.5), isFalse);
    });

    test('порог строгий: ровно 99,9% ещё не пусто, больше — пусто', () {
      expect(isBlankShare(0.999), isFalse);
      expect(isBlankShare(0.9991), isTrue);
      expect(isBlankShare(1.0), isTrue);
    });

    test('пустая выборка: доля 0', () {
      expect(dominantColor(Uint8List(0), 0, 0).share, 0);
    });
  });

  group('blankLine по PNG', () {
    for (final channels in [3, 4]) {
      test('сплошной белый снимок ($channels канала) пустой', () {
        final line = blankLine(
          '02_overview_top_a1.0',
          filled(200, 200, channels),
        );
        expect(line, isNotNull);
        expect(line, startsWith('BLANK '));
        expect(line, contains('#FDFDFD'));
        expect(line, contains('100.00%'));
      });

      test('снимок с небольшим содержимым не пустой ($channels канала)', () {
        // 200 из 40000 пикселей = 0,5% другого цвета: не пусто
        final others = [
          for (var x = 0; x < 100; x++) ...[(x, 3), (x, 4)],
        ];
        expect(
          blankLine('x', filled(200, 200, channels, others: others)),
          isNull,
        );
      });
    }

    test('мелкие детали меньше 0,1% не спасают: снимок пустой', () {
      // 30 других пикселей из 40000 = 0,075%; выборка идёт с шагом 4, детали вне её узлов
      final others = [for (var x = 0; x < 30; x++) (x * 4 + 1, 9)];
      expect(blankLine('x', filled(200, 200, 4, others: others)), isNotNull);
    });

    test('нечитаемый PNG пустым не считается', () {
      expect(blankLine('x', Uint8List.fromList([1, 2, 3])), isNull);
    });
  });
}
