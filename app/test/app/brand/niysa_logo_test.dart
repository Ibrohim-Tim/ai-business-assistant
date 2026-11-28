import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app/app/brand.dart';
import 'package:app/app/brand/niysa_logo.dart';
import 'package:app/app/brand/niysa_paths.dart';
import 'package:app/app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

// Логотип: пропорции из констант путей, семантика, независимость от масштаба шрифта и отрисовка в картинку с проверкой пикселей.

const Key _shot = Key('logo-shot');

/// Пиксель картинки (прямой доступ к байтам RGBA) как `0xAARRGGBB`.
int _pixel(ByteData rgba, int width, int x, int y) {
  final o = (y * width + x) * 4;
  final r = rgba.getUint8(o),
      g = rgba.getUint8(o + 1),
      b = rgba.getUint8(o + 2);
  final a = rgba.getUint8(o + 3);
  return (a << 24) | (r << 16) | (g << 8) | b;
}

/// Рисует [logo] на фоне [background] в картинку шириной [width] (масштаб 1) и отдаёт её пиксели.
Future<({ByteData data, int width, int height})> _render(
  WidgetTester tester,
  Widget logo, {
  required Color background,
  ThemeData? theme,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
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

bool _near(int argb, Color c, {int tolerance = 2}) {
  int d(int shift, double v) =>
      (((argb >> shift) & 0xFF) - (v * 255).round()).abs();
  return d(16, c.r) <= tolerance &&
      d(8, c.g) <= tolerance &&
      d(0, c.b) <= tolerance;
}

void main() {
  group('пропорции', () {
    testWidgets('надпись: высота из констант путей, ширина как задана', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: NiysaWordmark(width: 300),
          ),
        ),
      );
      final size = tester.getSize(find.byType(NiysaWordmark));
      expect(size.width, 300);
      expect(
        size.height,
        closeTo(300 * niysaWordmarkHeight / niysaWordmarkWidth, 1e-9),
      );
      expect(NiysaWordmark.heightFor(300), size.height);
    });

    testWidgets('монограмма: высота из констант путей', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: NiysaMonogram(width: 120),
          ),
        ),
      );
      final size = tester.getSize(find.byType(NiysaMonogram));
      expect(size.width, 120);
      expect(
        size.height,
        closeTo(120 * niysaMonogramHeight / niysaMonogramWidth, 1e-9),
      );
    });

    testWidgets('без ширины берётся ширина по умолчанию', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [NiysaWordmark(), NiysaMonogram()],
            ),
          ),
        ),
      );
      expect(
        tester.getSize(find.byType(NiysaWordmark)).width,
        NiysaWordmark.defaultWidth,
      );
      expect(
        tester.getSize(find.byType(NiysaMonogram)).width,
        NiysaMonogram.defaultWidth,
      );
    });

    test('в константах пути плашка лежит внутри габаритов рисунка', () {
      expect(
        niysaWordmarkBarLeft + niysaWordmarkBarWidth,
        lessThan(niysaWordmarkWidth),
      );
      expect(niysaWordmarkBarTop, greaterThanOrEqualTo(0));
      // монограмма: плашка в габаритах (раньше был запас +100, он скрывал выход за край)
      expect(
        niysaMonogramBarLeft + niysaMonogramBarWidth,
        lessThanOrEqualTo(niysaMonogramWidth + 0.01),
      );
    });
  });

  group('семантика и масштаб шрифта', () {
    testWidgets('одна подпись для чтения с экрана, рисунок вне семантики', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        const MaterialApp(
          home: Column(children: [NiysaWordmark(), NiysaMonogram()]),
        ),
      );
      expect(find.bySemanticsLabel(appNameSpoken), findsNWidgets(2));
      expect(find.bySemanticsLabel(appName), findsNothing);
      final node = tester.getSemantics(find.byType(NiysaWordmark));
      expect(node.label, appNameSpoken);
      expect(node.getSemanticsData().label, appNameSpoken);
      var children = 0;
      node.visitChildren((_) {
        children++;
        return true;
      });
      expect(children, 0, reason: 'excludeSemantics: потомков нет');
      handle.dispose();
    });

    for (final scale in [1.0, 2.0, 3.0]) {
      testWidgets('размер не зависит от масштаба шрифта ($scale)', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const Align(
              alignment: Alignment.topLeft,
              child: NiysaWordmark(width: 200),
            ),
          ),
        );
        final size = tester.getSize(find.byType(NiysaWordmark));
        expect(size.width, 200);
        expect(size.height, closeTo(NiysaWordmark.heightFor(200), 1e-9));
      });
    }
  });

  group('отрисовка: пиксели', () {
    // Точки в единицах шрифта (em = 1000), как в niysa_paths.dart; переводятся в пиксели масштабом ширины.
    const wordWidth = 300.0;
    final k = wordWidth / niysaWordmarkWidth;
    int px(double v) => (v * k).round();

    for (final dark in [false, true]) {
      testWidgets(
        'надпись, ${dark ? 'тёмная' : 'светлая'} тема: плашка жёлтая бренда, ствол N цвета букв, зазор фона',
        (tester) async {
          final palette = AppPalette.of(
            dark ? Brightness.dark : Brightness.light,
          );
          final letters = palette.text;
          final shot = await _render(
            tester,
            NiysaWordmark(width: wordWidth, color: letters),
            background: palette.background,
            theme: buildAppTheme(dark ? Brightness.dark : Brightness.light),
          );
          expect(shot.width, wordWidth.round());
          expect(shot.height, NiysaWordmark.heightFor(wordWidth).ceil());
          int at(double x, double y) =>
              _pixel(shot.data, shot.width, px(x), px(y));

          // центр плашки над «i»
          final barCx = niysaWordmarkBarLeft + niysaWordmarkBarWidth / 2;
          final barCy = niysaWordmarkBarTop + niysaWordmarkBarHeight / 2;
          expect(
            _near(at(barCx, barCy), BrandColors.yellow),
            isTrue,
            reason: 'плашка ${at(barCx, barCy).toRadixString(16)}',
          );
          // ствол «N» (левая вертикаль) и ствол «i»
          expect(_near(at(88, 600), letters), isTrue);
          expect(_near(at(800, 470), letters), isTrue);
          // между «N» и «i» фон
          expect(_near(at(680, 500), palette.background), isTrue);
          // плашка не затёрта цветом букв и наоборот
          expect(_near(at(barCx, barCy), letters), isFalse);
        },
      );
    }

    testWidgets('цвет плашки задаётся снаружи, буквы белые по умолчанию', (
      tester,
    ) async {
      final shot = await _render(
        tester,
        const NiysaWordmark(width: wordWidth, barColor: Color(0xFFFF0000)),
        background: BrandColors.teal,
      );
      int at(double x, double y) => _pixel(shot.data, shot.width, px(x), px(y));
      expect(_near(at(800, 83), const Color(0xFFFF0000)), isTrue);
      expect(_near(at(88, 600), BrandColors.white), isTrue);
    });

    testWidgets('монограмма: плашка, ствол N, ствол «i», цвета как у надписи', (
      tester,
    ) async {
      const width = 400.0;
      final m = width / niysaMonogramWidth;
      final shot = await _render(
        tester,
        const NiysaMonogram(width: width),
        background: BrandColors.teal,
      );
      int at(double x, double y) =>
          _pixel(shot.data, shot.width, (x * m).round(), (y * m).round());
      expect(shot.width, width.round());
      expect(shot.height, NiysaMonogram.heightFor(width).ceil());
      expect(_near(at(800, 83), BrandColors.yellow), isTrue);
      expect(_near(at(88, 600), BrandColors.white), isTrue);
      expect(_near(at(800, 470), BrandColors.white), isTrue);
      expect(_near(at(680, 500), BrandColors.teal), isTrue);
    });
  });

  group('размеры от 24 до 600 pt', () {
    for (final width in [24.0, 36.0, 72.0, 160.0, 300.0, 600.0]) {
      for (final mono in [false, true]) {
        testWidgets(
          '${mono ? 'монограмма' : 'надпись'} $width: рисуется без ошибок',
          (tester) async {
            final logo = mono
                ? NiysaMonogram(width: width)
                : NiysaWordmark(width: width);
            final shot = await _render(
              tester,
              logo,
              background: BrandColors.teal,
            );
            expect(tester.takeException(), isNull);
            expect(shot.width, width.round());
            final expectedH = mono
                ? NiysaMonogram.heightFor(width)
                : NiysaWordmark.heightFor(width);
            expect(shot.height, expectedH.ceil());
            // на картинке есть и буквы, и жёлтая плашка, и фон (не пустая и не сплошная заливка)
            // На 24 pt штрихи уже пикселя и смешиваются с фоном, поэтому считаем по признакам, а не по точному цвету: «светлее
            // фона и не жёлтое» (буква), «жёлтое: красный заметно выше синего» (плашка), «почти фон».
            var letters = 0, yellow = 0, background = 0;
            for (var y = 0; y < shot.height; y++) {
              for (var x = 0; x < shot.width; x++) {
                final p = _pixel(shot.data, shot.width, x, y);
                final r = (p >> 16) & 0xFF, b = p & 0xFF;
                if (r - b > 60) {
                  yellow++;
                } else if (r > 0x12 + 30 && b > 0x6F + 20) {
                  letters++;
                } else if (_near(p, BrandColors.teal, tolerance: 8)) {
                  background++;
                }
              }
            }
            expect(letters, greaterThan(0));
            expect(yellow, greaterThan(0));
            expect(background, greaterThan(0));
          },
        );
      }
    }
  });
}
