import 'dart:io';
import 'dart:ui' as ui;

import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/brand/niysa_letters.dart';
import 'package:app/app/brand/niysa_logo.dart';
import 'package:app/app/brand/niysa_paths.dart';
import 'package:app/app/money_loader.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/auth/ui/splash_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Заставка загрузки (этап 8Б, шов с запуском 8М): фон как у нативной (бирюзовый бренда), слово по центру и с первого кадра то же, что на
// LaunchScreen (без появления букв и плашки), под словом дорожка честного прогресса: до готовности не выше 90%, после добегает до 100%; показ не короче 700 мс,
// искусственных пауз нет. Время поддельное.

const _size = Size(402, 874);

Widget _host(SplashGate gate) => MaterialApp(
  theme: buildAppTheme(),
  home: SplashScreen(gate: gate),
);

Future<void> _show(WidgetTester tester, SplashGate gate) async {
  tester.view.physicalSize = _size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_host(gate));
}

void _motion() {
  final before = moneyLoaderAnimationsEnabled;
  moneyLoaderAnimationsEnabled = true;
  addTearDown(() => moneyLoaderAnimationsEnabled = before);
}

double _progress(WidgetTester tester) {
  final box = find.byKey(const Key('splash-progress'));
  if (box.evaluate().isEmpty) return 0;
  return tester.getSize(box).width / splashTrackWidth;
}

void main() {
  group('вид', () {
    testWidgets('фон бирюзовый бренда, как у LaunchScreen.storyboard', (
      tester,
    ) async {
      await _show(tester, SplashGate(cold: false));
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
        BrandColors.teal,
      );
      expect(BrandColors.teal, const Color(0xFF12606F));
    });

    testWidgets('слово шириной 220 pt по центру, как у нативной заставки', (
      tester,
    ) async {
      await _show(tester, SplashGate(cold: false));
      final center = tester.getCenter(
        find
            .byType(SizedBox)
            .evaluate()
            .map((e) => find.byWidget(e.widget))
            .firstWhere((f) {
              final box = tester.getSize(f);
              return box.width == splashWordmarkWidth;
            }),
      );
      expect(center.dx, closeTo(_size.width / 2, 0.01));
      expect(center.dy, closeTo(_size.height / 2, 0.01));
    });

    testWidgets('повторный показ (не холодный старт): дорожки нет', (
      tester,
    ) async {
      await _show(tester, SplashGate(cold: false));
      expect(find.byKey(const Key('splash-progress')), findsNothing);
    });
  });

  group('чистые функции времени', () {
    test('до готовности прогресс идёт к 90% и не достигает его', () {
      var prev = -1.0;
      for (var ms = 0; ms <= 20000; ms += 100) {
        final p = splashProgressAt(Duration(milliseconds: ms));
        expect(
          p,
          ms <= 5000
              ? lessThan(splashProgressCap)
              : lessThanOrEqualTo(splashProgressCap),
        );
        expect(p, greaterThanOrEqualTo(prev));
        prev = p;
      }
      expect(splashProgressAt(const Duration(seconds: 60)), closeTo(0.9, 1e-6));
      expect(splashProgressAt(Duration.zero), 0);
    });

    test('готовность: за 250 мс добегает до 100%, не отступая назад', () {
      const readyAt = Duration(milliseconds: 300);
      final before = splashProgressAt(readyAt, readyAt: readyAt);
      expect(before, closeTo(splashProgressAt(readyAt), 1e-9));
      var prev = before;
      for (var ms = 300; ms <= 600; ms += 10) {
        final p = splashProgressAt(
          Duration(milliseconds: ms),
          readyAt: readyAt,
        );
        expect(p, greaterThanOrEqualTo(prev - 1e-12));
        prev = p;
      }
      expect(
        splashProgressAt(const Duration(milliseconds: 550), readyAt: readyAt),
        closeTo(1, 1e-9),
      );
    });

    test('закончена: готово, прогресс добежал и прошло не меньше 700 мс', () {
      expect(
        splashFinishedAt(const Duration(seconds: 5)),
        isFalse,
        reason: 'не готово: ждём сколько нужно',
      );
      const early = Duration(milliseconds: 50);
      expect(
        splashFinishedAt(const Duration(milliseconds: 699), readyAt: early),
        isFalse,
      );
      expect(
        splashFinishedAt(const Duration(milliseconds: 700), readyAt: early),
        isTrue,
      );
      const late = Duration(milliseconds: 1000);
      expect(
        splashFinishedAt(const Duration(milliseconds: 1249), readyAt: late),
        isFalse,
        reason: 'прогресс ещё добегает',
      );
      expect(
        splashFinishedAt(const Duration(milliseconds: 1250), readyAt: late),
        isTrue,
      );
    });
  });

  group('экран на поддельных часах', () {
    testWidgets('показ не короче 700 мс, хотя состояние готово сразу', (
      tester,
    ) async {
      _motion();
      final gate = SplashGate();
      await _show(tester, gate);
      gate.markReady();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(gate.done, isFalse);
      await tester.pump(const Duration(milliseconds: 90));
      expect(gate.done, isFalse, reason: '699 мс');
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      expect(gate.done, isTrue);
    });

    testWidgets(
      'пока состояние не готово, прогресс не выше 90% и заставка держится',
      (tester) async {
        _motion();
        final gate = SplashGate();
        await _show(tester, gate);
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          expect(_progress(tester), lessThanOrEqualTo(0.9 + 1e-6));
        }
        expect(gate.done, isFalse);
        expect(_progress(tester), closeTo(0.9, 0.01));
        gate.markReady();
        await tester.pump();
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(
          _progress(tester),
          closeTo(1, 0.01),
          reason: 'добежал до 100% после готовности',
        );
        expect(gate.done, isTrue);
      },
    );

    testWidgets(
      'без движения (тесты, «Уменьшить движение»): заставка кончается, как только состояние готово',
      (tester) async {
        final gate = SplashGate();
        await _show(tester, gate);
        expect(gate.done, isFalse);
        gate.markReady();
        await tester.pump();
        await tester.pump();
        expect(gate.done, isTrue);
      },
    );

    testWidgets('не холодный старт: заставка уже «сыграна»', (tester) async {
      expect(SplashGate(cold: false).done, isTrue);
      expect(SplashGate().done, isFalse);
    });
  });

  group('шов с LaunchScreen (8М): первый кадр заставки равен экрану запуска', () {
    // Спека экрана запуска читается из самих файлов iOS: размер картинки и её центровка (storyboard), цвет (colorset), содержимое
    // (LaunchImage@3x.png).
    ({double width, double height}) launchImageSize() {
      final xml = File('ios/Runner/Base.lproj/LaunchScreen.storyboard')
          .readAsStringSync();
      final m = RegExp(
        r'<image name="LaunchImage" width="(\d+)" height="(\d+)"',
      ).firstMatch(xml)!;
      // картинка по центру вида (центр по X и по Y к центру вида), не по безопасной области
      expect(
        RegExp(
          r'firstAttribute="centerX" secondItem="Ze5-6b-2t3" secondAttribute="centerX"',
        ).hasMatch(xml),
        isTrue,
      );
      expect(
        RegExp(
          r'firstAttribute="centerY" secondItem="Ze5-6b-2t3" secondAttribute="centerY"',
        ).hasMatch(xml),
        isTrue,
      );
      expect(xml, contains('contentMode="center"'));
      return (
        width: double.parse(m.group(1)!),
        height: double.parse(m.group(2)!),
      );
    }

    Rect launchRect(Size screen) {
      final img = launchImageSize();
      return Rect.fromCenter(
        center: screen.center(Offset.zero),
        width: img.width,
        height: img.height,
      );
    }

    Future<void> showAt(WidgetTester tester, Size size) async {
      _motion();
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = size * 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_host(SplashGate()));
    }

    for (final size in const [Size(390, 844), Size(402, 874)]) {
      final name = '${size.width.toInt()} × ${size.height.toInt()}';

      testWidgets(
        '$name: t = 0: прямоугольник слова равен слову экрана запуска (допуск 1 pt)',
        (tester) async {
          await showAt(tester, size);
          final word = tester.getRect(find.byType(NiysaWordmark));
          final launch = launchRect(size);
          expect(word.left, closeTo(launch.left, 1), reason: 'левый край');
          expect(word.right, closeTo(launch.right, 1), reason: 'правый край');
          expect(word.top, closeTo(launch.top, 1), reason: 'верх');
          expect(word.bottom, closeTo(launch.bottom, 1), reason: 'низ');
          expect(word.center.dx, closeTo(size.width / 2, 0.5));
          expect(word.center.dy, closeTo(size.height / 2, 0.5));
        },
      );

      testWidgets(
        '$name: t = 0: все буквы и плашка полностью непрозрачны, размытия нет',
        (tester) async {
          await showAt(tester, size);
          // слово — одна надпись без анимации букв: ни поштучных букв с прозрачностью и подъёмом, ни Opacity/фильтров над ней
          expect(find.byType(NiysaWordmark), findsOneWidget);
          expect(find.byType(NiysaLetters), findsNothing);
          // ни фильтров над словом, ни полупрозрачности: произведение прозрачностей предков (Opacity, переход маршрута) равно 1
          for (final blocker in [ImageFiltered, BackdropFilter]) {
            expect(
              find.ancestor(
                of: find.byType(NiysaWordmark),
                matching: find.byType(blocker),
              ),
              findsNothing,
              reason: '$blocker над словом',
            );
          }
          var above = 1.0;
          for (final e
              in find
                  .ancestor(
                    of: find.byType(NiysaWordmark),
                    matching: find.byType(Opacity),
                  )
                  .evaluate()) {
            above *= (e.widget as Opacity).opacity;
          }
          for (final e
              in find
                  .ancestor(
                    of: find.byType(NiysaWordmark),
                    matching: find.byType(FadeTransition),
                  )
                  .evaluate()) {
            above *= (e.widget as FadeTransition).opacity.value;
          }
          expect(above, 1.0, reason: 'слово не просвечивает на первом кадре');
          final paint = find.descendant(
            of: find.byType(NiysaWordmark),
            matching: find.byType(CustomPaint),
          );
          // все пять букв одним контуром цвета бренда с альфой 1, плашка над «ı» жёлтая с альфой 1, полного размера
          expect(BrandColors.white.a, 1.0);
          expect(BrandColors.yellow.a, 1.0);
          expect(
            tester.renderObject(paint.first),
            paints
              ..path(color: BrandColors.white)
              ..rrect(color: BrandColors.yellow),
          );
          final bar = NiysaWordmark.barRectFor(splashWordmarkWidth);
          expect(bar.width, closeTo(44.2, 0.1), reason: 'плашка не уменьшена');
        },
      );

      testWidgets(
        '$name: слово не перерисовывается: тот же виджет, тот же прямоугольник и рисунок на кадрах 0, 100, 320, 600, 1000 мс',
        (tester) async {
          await showAt(tester, size);
          final element = tester.element(find.byType(NiysaWordmark));
          final rect = tester.getRect(find.byType(NiysaWordmark));
          for (final ms in [100, 220, 280, 400]) {
            await tester.pump(Duration(milliseconds: ms));
            expect(tester.element(find.byType(NiysaWordmark)), same(element));
            expect(tester.getRect(find.byType(NiysaWordmark)), rect);
            expect(find.byType(NiysaLetters), findsNothing);
            expect(
              tester.renderObject(
                find
                    .descendant(
                      of: find.byType(NiysaWordmark),
                      matching: find.byType(CustomPaint),
                    )
                    .first,
              ),
              paints
                ..path(color: BrandColors.white)
                ..rrect(color: BrandColors.yellow),
            );
          }
          // новое на заставке — только дорожка прогресса
          expect(find.byKey(const Key('splash-progress')), findsOneWidget);
        },
      );
    }

    testWidgets(
      'цвет фона заставки равен цвету LaunchBackground (colorset и storyboard)',
      (tester) async {
        final json = File(
          'ios/Runner/Assets.xcassets/LaunchBackground.colorset/Contents.json',
        ).readAsStringSync();
        int comp(String name) => int.parse(
          RegExp('"$name" : "0x([0-9A-Fa-f]{2})"').firstMatch(json)!.group(1)!,
          radix: 16,
        );
        final fromAsset = Color.fromARGB(
          255,
          comp('red'),
          comp('green'),
          comp('blue'),
        );
        expect(BrandColors.teal, fromAsset);
        final xml = File('ios/Runner/Base.lproj/LaunchScreen.storyboard')
            .readAsStringSync();
        expect(
          xml,
          contains('<color key="backgroundColor" name="LaunchBackground"/>'),
        );
        await showAt(tester, const Size(390, 844));
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          fromAsset,
        );
      },
    );

    testWidgets(
      'картинка запуска (LaunchImage@3x): видимое слово и плашка лежат там же, где рисует заставка (допуск 1 pt)',
      (tester) async {
        final bytes = File(
          'ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage@3x.png',
        ).readAsBytesSync();
        final raw = await tester.runAsync(() async {
          final codec = await ui.instantiateImageCodec(bytes);
          final image = (await codec.getNextFrame()).image;
          final data = (await image.toByteData())!;
          return (image.width, image.height, data);
        });
        final (w, h, data) = raw!;
        const scale = 3.0;
        final img = launchImageSize();
        expect(w / scale, img.width, reason: 'ширина картинки в pt');
        expect(h / scale, img.height, reason: 'высота картинки в pt');
        // границы видимых пикселей (альфа > 0,5) всего слова и жёлтой плашки, в pt от левого верхнего угла картинки
        var minX = w, minY = h, maxX = -1, maxY = -1;
        var bMinX = w, bMinY = h, bMaxX = -1, bMaxY = -1;
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final i = (y * w + x) * 4;
            final r = data.getUint8(i),
                g = data.getUint8(i + 1),
                b = data.getUint8(i + 2),
                a = data.getUint8(i + 3);
            if (a < 128) continue;
            if (x < minX) minX = x;
            if (y < minY) minY = y;
            if (x > maxX) maxX = x;
            if (y > maxY) maxY = y;
            if (r > 200 && g > 150 && g < 215 && b < 120) {
              if (x < bMinX) bMinX = x;
              if (y < bMinY) bMinY = y;
              if (x > bMaxX) bMaxX = x;
              if (y > bMaxY) bMaxY = y;
            }
          }
        }
        // что рисует заставка: контур букв и плашка в координатах слова шириной 220 (его левый верх — левый верх картинки по центру)
        const width = splashWordmarkWidth;
        final k = width / niysaWordmarkWidth;
        final letters = niysaWordmarkLetters().getBounds();
        final word = letters.expandToInclude(
          const Rect.fromLTWH(
            niysaWordmarkBarLeft,
            niysaWordmarkBarTop,
            niysaWordmarkBarWidth,
            niysaWordmarkBarHeight,
          ),
        );
        final wantWord = Rect.fromLTRB(
          word.left * k,
          word.top * k,
          word.right * k,
          word.bottom * k,
        );
        final haveWord = Rect.fromLTRB(
          minX / scale,
          minY / scale,
          (maxX + 1) / scale,
          (maxY + 1) / scale,
        );
        expect(haveWord.left, closeTo(wantWord.left, 1), reason: 'слово слева');
        expect(
          haveWord.right,
          closeTo(wantWord.right, 1),
          reason: 'слово справа',
        );
        expect(haveWord.top, closeTo(wantWord.top, 1), reason: 'слово сверху');
        expect(
          haveWord.bottom,
          closeTo(wantWord.bottom, 1),
          reason: 'слово снизу',
        );
        final wantBar = NiysaWordmark.barRectFor(width);
        final haveBar = Rect.fromLTRB(
          bMinX / scale,
          bMinY / scale,
          (bMaxX + 1) / scale,
          (bMaxY + 1) / scale,
        );
        expect(haveBar.left, closeTo(wantBar.left, 1), reason: 'плашка слева');
        expect(
          haveBar.right,
          closeTo(wantBar.right, 1),
          reason: 'плашка справа',
        );
        expect(haveBar.top, closeTo(wantBar.top, 1), reason: 'плашка сверху');
        expect(
          haveBar.bottom,
          closeTo(wantBar.bottom, 1),
          reason: 'плашка снизу',
        );
      },
    );
  });
}
