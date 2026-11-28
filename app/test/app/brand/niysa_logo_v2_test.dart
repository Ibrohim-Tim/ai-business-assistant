import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app/app/brand/niysa_logo.dart';
import 'package:app/app/brand/niysa_paths.dart';
import 'package:app/app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

// Логотип v2 (Inter Display ExtraBold со скруглёнными углами, жёлтая плашка-«пилюля»): геометрия из констант путей и пиксели.
// Единицы — шрифтовые (em = 1000), как в `niysa_paths.dart`; образец — `sheet.png` из пакета v2.
//
// Что держат тесты:
//  - плашка — пилюля: радиус = высота / 2, верх на уровне верха «N» (BarTop = 0);
//  - у надписи плашка длинная (503.91 × 134.38), у монограммы короткая и симметричная над «ı» (251.95 × 134.38): константы у
//    рисунков разные, общей геометрии нет;
//  - плашка монограммы уже «ı» + двух зазоров (иначе читается как «T») и не выходит за габариты рисунка;
//  - контуры букв заливаются по правилу evenOdd: просвет «a» остаётся фоном;
//  - пиксели: положение, размер (по площади), скругление и цвет плашки, верх на уровне «N».

const Key _shot = Key('v2-shot');

/// Контуры букв: границы каждого замкнутого контура (по порядку в пути).
List<Rect> _contours(Path letters) => [
  for (final m in letters.computeMetrics())
    m.extractPath(0, m.length).getBounds(),
];

Future<({ByteData data, int width, int height})> _render(
  WidgetTester tester,
  Widget logo, {
  required Color background,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: RepaintBoundary(
          key: _shot,
          child: ColoredBox(color: background, child: logo),
        ),
      ),
    ),
  );
  late ui.Image image;
  late ByteData data;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_shot),
    );
    image = await boundary.toImage();
    data = (await image.toByteData())!;
  });
  return (data: data, width: image.width, height: image.height);
}

int _pixel(ByteData rgba, int width, int x, int y) {
  final o = (y * width + x) * 4;
  return (rgba.getUint8(o + 3) << 24) |
      (rgba.getUint8(o) << 16) |
      (rgba.getUint8(o + 1) << 8) |
      rgba.getUint8(o + 2);
}

bool _near(int argb, Color c, {int tolerance = 3}) {
  int d(int shift, double v) =>
      (((argb >> shift) & 0xFF) - (v * 255).round()).abs();
  return d(16, c.r) <= tolerance &&
      d(8, c.g) <= tolerance &&
      d(0, c.b) <= tolerance;
}

/// Верхняя строка пикселей столбца [x], где цвет уже не фон; `-1`, если весь столбец фон.
int _firstInkRow(
  ({ByteData data, int width, int height}) shot,
  int x,
  Color background,
) {
  for (var y = 0; y < shot.height; y++) {
    if (!_near(_pixel(shot.data, shot.width, x, y), background, tolerance: 8)) {
      return y;
    }
  }
  return -1;
}

/// Сколько пикселей картинки жёлтые (красный заметно выше синего: у белого и бирюзового такого нет); края считаются как есть.
int _yellowPixels(({ByteData data, int width, int height}) shot) {
  var n = 0;
  for (var y = 0; y < shot.height; y++) {
    for (var x = 0; x < shot.width; x++) {
      final p = _pixel(shot.data, shot.width, x, y);
      if (((p >> 16) & 0xFF) - (p & 0xFF) > 60) n++;
    }
  }
  return n;
}

/// Площадь «пилюли» w × h с радиусом r.
double _pillArea(double w, double h, double r) =>
    w * h - (4 - 3.141592653589793) * r * r;

void main() {
  group('константы v2', () {
    test(
      'габариты надписи прежние: размеры логотипа на экранах не меняются',
      () {
        expect(niysaWordmarkWidth, 2506.89);
        expect(niysaWordmarkHeight, 931.64);
      },
    );

    test(
      'надпись: плашка длинная 503.91 × 134.38, скругление = высота / 2',
      () {
        expect(niysaWordmarkBarWidth, 503.91);
        expect(niysaWordmarkBarHeight, 134.38);
        expect(niysaWordmarkBarLeft, 682.85);
        expect(
          niysaWordmarkBarRadius,
          closeTo(niysaWordmarkBarHeight / 2, 0.01),
        );
      },
    );

    test(
      'монограмма: плашка короткая 251.95 × 134.38, скругление = высота / 2',
      () {
        expect(niysaMonogramBarWidth, 251.95);
        expect(niysaMonogramBarHeight, 134.38);
        expect(niysaMonogramBarLeft, 674.45);
        expect(
          niysaMonogramBarRadius,
          closeTo(niysaMonogramBarHeight / 2, 0.01),
        );
        expect(niysaMonogramWidth, 926.41);
        expect(niysaMonogramHeight, 727.54);
      },
    );

    test('у монограммы свои константы плашки: она вдвое короче надписи и начинается левее на другое место', () {
      expect(niysaMonogramBarWidth, lessThan(niysaWordmarkBarWidth));
      expect(
        niysaWordmarkBarWidth / niysaMonogramBarWidth,
        closeTo(2.0, 0.001),
      );
      expect(niysaMonogramBarLeft, isNot(niysaWordmarkBarLeft));
      expect(niysaMonogramWidth, isNot(niysaWordmarkWidth));
    });

    test('верх плашки на уровне верха «N» (BarTop = 0), у обоих рисунков', () {
      expect(niysaWordmarkBarTop, 0);
      expect(niysaMonogramBarTop, 0);
      for (final letters in [niysaWordmarkLetters(), niysaMonogramLetters()]) {
        final n = _contours(letters).first; // первый контур — «N»
        expect(n.left, 0);
        expect(n.top, closeTo(niysaWordmarkBarTop, 0.01));
        expect(letters.getBounds().top, closeTo(0, 0.01));
      }
    });

    test('плашка и буквы целиком внутри габаритов рисунка', () {
      for (final (w, h, left, top, bw, bh, letters) in [
        (
          niysaWordmarkWidth,
          niysaWordmarkHeight,
          niysaWordmarkBarLeft,
          niysaWordmarkBarTop,
          niysaWordmarkBarWidth,
          niysaWordmarkBarHeight,
          niysaWordmarkLetters(),
        ),
        (
          niysaMonogramWidth,
          niysaMonogramHeight,
          niysaMonogramBarLeft,
          niysaMonogramBarTop,
          niysaMonogramBarWidth,
          niysaMonogramBarHeight,
          niysaMonogramLetters(),
        ),
      ]) {
        expect(left, greaterThanOrEqualTo(0));
        expect(top, greaterThanOrEqualTo(0));
        expect(left + bw, lessThanOrEqualTo(w + 0.01));
        expect(top + bh, lessThanOrEqualTo(h));
        final b = letters.getBounds();
        expect(b.left, greaterThanOrEqualTo(0));
        expect(b.top, greaterThanOrEqualTo(0));
        expect(b.right, lessThanOrEqualTo(w + 0.01));
        expect(b.bottom, lessThanOrEqualTo(h + 0.01));
      }
    });

    test('ширина плашки надписи: над «ı» и частью следующей буквы, не выходит за габариты', () {
      final c = _contours(niysaWordmarkLetters());
      final dotless = c[1]; // «ı»
      expect(niysaWordmarkBarLeft, lessThan(dotless.left));
      expect(
        niysaWordmarkBarLeft + niysaWordmarkBarWidth,
        greaterThan(dotless.right),
      );
      expect(
        niysaWordmarkBarLeft + niysaWordmarkBarWidth,
        lessThan(niysaWordmarkWidth),
      );
    });
  });

  group('монограмма: плашка уже «ı» с двумя зазорами', () {
    // Контуры монограммы: «N» и «ı». Зазор — между правым краем «N» и левым краем «ı».
    final contours = _contours(niysaMonogramLetters());

    test('в монограмме два контура: «N» и «ı»', () {
      expect(contours, hasLength(2));
    });

    test('ширина плашки < ширина «ı» + 2 зазора (иначе читается как «T»)', () {
      final n = contours[0], dotless = contours[1];
      final gap = dotless.left - n.right;
      expect(gap, greaterThan(0));
      expect(
        niysaMonogramBarWidth,
        lessThan(dotless.width + 2 * gap),
        reason:
            'плашка ${niysaMonogramBarWidth.toStringAsFixed(2)} ≥ «ı» ${dotless.width.toStringAsFixed(2)} + 2 × зазор ${gap.toStringAsFixed(2)}',
      );
      // и шире самой «ı»: иначе это уже не «пилюля над ı», а усечённая
      expect(niysaMonogramBarWidth, greaterThan(dotless.width));
    });

    test('плашка симметрична над «ı»: центры совпадают, свесы слева и справа равны', () {
      final dotless = contours[1];
      final barCenter = niysaMonogramBarLeft + niysaMonogramBarWidth / 2;
      expect(barCenter, closeTo(dotless.center.dx, 0.1));
      final overLeft = dotless.left - niysaMonogramBarLeft;
      final overRight =
          niysaMonogramBarLeft + niysaMonogramBarWidth - dotless.right;
      expect(overLeft, closeTo(overRight, 0.1));
    });

    test(
      'плашка не доходит до «N»: между ней и правым краем «N» остаётся фон',
      () {
        final n = contours[0];
        expect(niysaMonogramBarLeft, greaterThan(n.right));
      },
    );

    test('плашка не выходит за габариты рисунка (слева — от нуля, справа — до его ширины)', () {
      expect(niysaMonogramBarLeft, greaterThanOrEqualTo(0));
      expect(
        niysaMonogramBarLeft + niysaMonogramBarWidth,
        lessThanOrEqualTo(niysaMonogramWidth + 0.01),
      );
    });

    test('плашка короче, чем была бы плашка надписи: общая геометрия не используется', () {
      final dotless = contours[1];
      final gap = dotless.left - contours[0].right;
      expect(niysaWordmarkBarWidth, greaterThan(dotless.width + 2 * gap));
    });
  });

  group('заливка evenOdd', () {
    test('контуры надписи и монограммы заданы с PathFillType.evenOdd', () {
      expect(niysaWordmarkLetters().fillType, PathFillType.evenOdd);
      expect(niysaMonogramLetters().fillType, PathFillType.evenOdd);
    });

    test('просвет «a» — дыра в пути: внутри внешнего контура, но не внутри заливки', () {
      final letters = niysaWordmarkLetters();
      final c = _contours(letters);
      final outer = c[4], counter = c[5];
      expect(outer.contains(counter.topLeft), isTrue);
      expect(outer.contains(counter.bottomRight), isTrue);
      expect(letters.contains(counter.center), isFalse);
      // а сама буква рядом заполнена: левее просвета, внутри «a»
      expect(
        letters.contains(Offset(counter.left - 40, counter.center.dy)),
        isTrue,
      );
    });
  });

  group('пиксели', () {
    const wordWidth =
        780.0; // меньше ширины экрана теста (800), иначе картинка обрезается
    const monoWidth = 600.0;

    testWidgets(
      'надпись: плашка жёлтая бренда, верх на уровне «N», углы скруглены',
      (tester) async {
        final shot = await _render(
          tester,
          const NiysaWordmark(width: wordWidth),
          background: BrandColors.teal,
        );
        const k = wordWidth / niysaWordmarkWidth;
        int at(double x, double y) =>
            _pixel(shot.data, shot.width, (x * k).round(), (y * k).round());
        const left = niysaWordmarkBarLeft,
            top = niysaWordmarkBarTop,
            w = niysaWordmarkBarWidth,
            h = niysaWordmarkBarHeight,
            r = niysaWordmarkBarRadius;

        // центр и середина обоих концов плашки: жёлтые
        expect(
          _near(at(left + w / 2, top + h / 2), BrandColors.yellow),
          isTrue,
        );
        expect(_near(at(left + r, top + h / 2), BrandColors.yellow), isTrue);
        expect(
          _near(at(left + w - r, top + h / 2), BrandColors.yellow),
          isTrue,
        );
        // у углов: внутри скругления жёлтый, снаружи (по диагонали) фон: радиус действительно высота / 2
        for (final corner in [
          (left, top, 1.0, 1.0),
          (left + w, top, -1.0, 1.0),
          (left, top + h, 1.0, -1.0),
          (left + w, top + h, -1.0, -1.0),
        ]) {
          final (cx, cy, sx, sy) = corner;
          expect(
            _near(at(cx + sx * 0.15 * r, cy + sy * 0.15 * r), BrandColors.teal),
            isTrue,
            reason: 'угол плашки ($cx, $cy) не скруглён',
          );
          expect(
            _near(at(cx + sx * 0.5 * r, cy + sy * 0.5 * r), BrandColors.yellow),
            isTrue,
            reason: 'внутри скругления ($cx, $cy) должен быть жёлтый',
          );
        }
        // над плашкой и под ней фон; плашка не заходит на «y» ниже
        expect(_near(at(left + w / 2, top + h + 30), BrandColors.teal), isTrue);

        // верх на уровне «N»: первая строка с цветом в столбце ствола «N» и в столбце плашки одна и та же
        final nRow = _firstInkRow(shot, (88 * k).round(), BrandColors.teal);
        final barRow = _firstInkRow(
          shot,
          ((left + w / 2) * k).round(),
          BrandColors.teal,
        );
        expect(nRow, isNonNegative);
        expect(barRow, isNonNegative);
        expect((nRow - barRow).abs(), lessThanOrEqualTo(1));
        expect(
          barRow,
          lessThanOrEqualTo(1),
        ); // BarTop = 0: плашка у самого верха рисунка
      },
    );

    testWidgets(
      'надпись: площадь жёлтого равна площади «пилюли» из констант (размер и скругление)',
      (tester) async {
        final shot = await _render(
          tester,
          const NiysaWordmark(width: wordWidth),
          background: BrandColors.teal,
        );
        const k = wordWidth / niysaWordmarkWidth;
        final expected =
            _pillArea(
              niysaWordmarkBarWidth,
              niysaWordmarkBarHeight,
              niysaWordmarkBarRadius,
            ) *
            k *
            k;
        expect(_yellowPixels(shot), closeTo(expected, expected * 0.03));
      },
    );

    testWidgets(
      'монограмма: короткая плашка жёлтая, положение, скругление, верх на уровне «N»',
      (tester) async {
        final shot = await _render(
          tester,
          const NiysaMonogram(width: monoWidth),
          background: BrandColors.teal,
        );
        const k = monoWidth / niysaMonogramWidth;
        int at(double x, double y) =>
            _pixel(shot.data, shot.width, (x * k).round(), (y * k).round());
        const left = niysaMonogramBarLeft,
            top = niysaMonogramBarTop,
            w = niysaMonogramBarWidth,
            h = niysaMonogramBarHeight,
            r = niysaMonogramBarRadius;

        expect(shot.width, monoWidth.round());
        expect(
          _near(at(left + w / 2, top + h / 2), BrandColors.yellow),
          isTrue,
        );
        expect(_near(at(left + r, top + h / 2), BrandColors.yellow), isTrue);
        expect(
          _near(at(left + w - r, top + h / 2), BrandColors.yellow),
          isTrue,
        );
        // скругление на обоих концах
        expect(
          _near(at(left + 0.15 * r, top + 0.15 * r), BrandColors.teal),
          isTrue,
        );
        expect(
          _near(at(left + w - 0.15 * r, top + 0.15 * r), BrandColors.teal),
          isTrue,
        );
        expect(
          _near(at(left + 0.5 * r, top + 0.5 * r), BrandColors.yellow),
          isTrue,
        );
        // слева от плашки (над зазором между «N» и «ı») — фон, это не длинная черта надписи
        expect(_near(at(left - 18, top + h / 2), BrandColors.teal), isTrue);

        final nRow = _firstInkRow(shot, (88 * k).round(), BrandColors.teal);
        final barRow = _firstInkRow(
          shot,
          ((left + w / 2) * k).round(),
          BrandColors.teal,
        );
        expect((nRow - barRow).abs(), lessThanOrEqualTo(1));
        expect(barRow, lessThanOrEqualTo(1));
      },
    );

    testWidgets(
      'монограмма: площадь жёлтого равна площади короткой «пилюли», а не длинной',
      (tester) async {
        final shot = await _render(
          tester,
          const NiysaMonogram(width: monoWidth),
          background: BrandColors.teal,
        );
        const k = monoWidth / niysaMonogramWidth;
        final short =
            _pillArea(
              niysaMonogramBarWidth,
              niysaMonogramBarHeight,
              niysaMonogramBarRadius,
            ) *
            k *
            k;
        final long =
            _pillArea(
              niysaWordmarkBarWidth,
              niysaWordmarkBarHeight,
              niysaWordmarkBarRadius,
            ) *
            k *
            k;
        final got = _yellowPixels(shot);
        expect(got, closeTo(short, short * 0.03));
        expect((got - long).abs(), greaterThan(short * 0.5));
      },
    );

    testWidgets('drawBar: false рисует одни буквы, по умолчанию плашка есть', (
      tester,
    ) async {
      final withBar = await _render(
        tester,
        const NiysaWordmark(width: wordWidth),
        background: BrandColors.teal,
      );
      final noBar = await _render(
        tester,
        const NiysaWordmark(width: wordWidth, drawBar: false),
        background: BrandColors.teal,
      );
      expect(_yellowPixels(withBar), greaterThan(1000));
      expect(_yellowPixels(noBar), 0, reason: 'без плашки жёлтого нет');
      // буквы те же: ствол «N» цвета букв и без плашки
      const k = wordWidth / niysaWordmarkWidth;
      final stem = _pixel(
        noBar.data,
        noBar.width,
        (88 * k).round(),
        (600 * k).round(),
      );
      expect(_near(stem, BrandColors.white), isTrue);
      // у монограммы такого параметра нет: плашка всегда
      final mono = await _render(
        tester,
        const NiysaMonogram(width: 300),
        background: BrandColors.teal,
      );
      expect(_yellowPixels(mono), greaterThan(300));
    });

    testWidgets(
      'жёлтый цвет плашки — янтарный бренда, не зависит от цвета букв',
      (tester) async {
        for (final letters in [
          BrandColors.white,
          BrandColors.teal,
          const Color(0xFF000000),
        ]) {
          final shot = await _render(
            tester,
            NiysaWordmark(width: 400, color: letters),
            background: const Color(0xFFF5F5F0),
          );
          const k = 400 / niysaWordmarkWidth;
          final p = _pixel(
            shot.data,
            shot.width,
            ((niysaWordmarkBarLeft + niysaWordmarkBarWidth / 2) * k).round(),
            ((niysaWordmarkBarTop + niysaWordmarkBarHeight / 2) * k).round(),
          );
          expect(_near(p, BrandColors.yellow), isTrue);
        }
        expect(BrandColors.yellow, const Color(0xFFF2B544));
      },
    );

    testWidgets(
      'evenOdd на экране: просвет «a» остаётся цветом фона, сама «a» цвета букв',
      (tester) async {
        final shot = await _render(
          tester,
          const NiysaWordmark(width: wordWidth),
          background: BrandColors.teal,
        );
        const k = wordWidth / niysaWordmarkWidth;
        final counter = _contours(niysaWordmarkLetters())[5];
        int at(double x, double y) =>
            _pixel(shot.data, shot.width, (x * k).round(), (y * k).round());
        expect(
          _near(at(counter.center.dx, counter.center.dy), BrandColors.teal),
          isTrue,
        );
        expect(
          _near(at(counter.left - 40, counter.center.dy), BrandColors.white),
          isTrue,
        );
      },
    );
  });
}
