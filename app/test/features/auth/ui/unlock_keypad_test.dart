import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/brand/face_id_icon.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/auth/ui/pin_pad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/pin_ui.dart';
import '../../../support/roboto.dart';

// Клавиатура экрана разблокировки (этап 8Б): круглые кнопки 83 pt (на узком экране (ширина − 2×36 − 2×18) / 3, не меньше 64), зазоры
// 12 по вертикали и 18 по горизонтали, цифра 30, пять точек по 14 pt, подпись «Введите код»; нижний ряд «Забыли код?», 0, значок Face ID.
// Доступность: подписи «1»…«9», «0», «Удалить», «Face ID», «введено N из 5».

Future<void> _pump(
  WidgetTester tester,
  double width, {
  bool faceId = true,
  double height = 900,
  double scale = 1,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.dark),
      home: Scaffold(
        body: Center(
          child: PinPad(
            title: 'Введите код',
            leftLabel: 'Забыли код?',
            onLeft: () {},
            showFaceId: faceId,
            onFaceId: () {},
            onComplete: (_) async => PinPadVerdict.rejected,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Size _keySize(WidgetTester tester, String digit) {
  final shell = find.ancestor(
    of: digitKey(digit),
    matching: find.byType(SizedBox),
  );
  return tester.getSize(shell.first);
}

void main() {
  setUpAll(loadRoboto);

  group('размеры кнопок по ширине экрана', () {
    test(
      'формула: 83 на широком, (ширина − 72 − 36) / 3 на узком, не меньше 64',
      () {
        expect(pinKeySizeFor(430), 83);
        expect(pinKeySizeFor(402), 83);
        expect(pinKeySizeFor(390), 83);
        expect(pinKeySizeFor(375), 83, reason: '(375 − 72 − 36) / 3 = 89 > 83');
        expect(pinKeySizeFor(340), closeTo((340 - 72 - 36) / 3, 1e-9));
        expect(pinKeySizeFor(320), closeTo((320 - 72 - 36) / 3, 1e-9));
        expect(pinKeySizeFor(300), 64);
        expect(pinKeySizeFor(200), 64);
      },
    );

    for (final width in [320.0, 375.0, 430.0]) {
      testWidgets('ширина $width: размер клавиши, зазоры, точки', (
        tester,
      ) async {
        await _pump(tester, width);
        final size = pinKeySizeFor(width);
        expect(_keySize(tester, '5').width, closeTo(size, 0.01));
        expect(_keySize(tester, '5').height, closeTo(size, 0.01));
        // горизонтальный зазор 18, вертикальный 12
        final one = tester.getRect(
          find
              .ancestor(of: digitKey('1'), matching: find.byType(SizedBox))
              .first,
        );
        final two = tester.getRect(
          find
              .ancestor(of: digitKey('2'), matching: find.byType(SizedBox))
              .first,
        );
        final four = tester.getRect(
          find
              .ancestor(of: digitKey('4'), matching: find.byType(SizedBox))
              .first,
        );
        expect(two.left - one.right, closeTo(18, 0.01));
        expect(four.top - one.bottom, closeTo(12, 0.01));
        expect(find.byType(FaceIdIcon), findsOneWidget);
        expect(emptyDots(tester), 5);
        final dot = tester.getSize(
          find.byKey(const ValueKey('pin-dot-empty-0')),
        );
        expect(dot, const Size(14, 14));
        final digit = tester.widget<Text>(
          find.descendant(of: find.byType(PinPad), matching: find.text('5')),
        );
        expect(digit.style!.fontSize, 30);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('нижний ряд и подписи', () {
    testWidgets('слева «Забыли код?», в середине 0, справа значок Face ID', (
      tester,
    ) async {
      await _pump(tester, 390);
      final forgot = tester.getCenter(find.text('Забыли код?'));
      final zero = tester.getCenter(digitKey('0'));
      final face = tester.getCenter(faceIdKey);
      expect(forgot.dx, lessThan(zero.dx));
      expect(face.dx, greaterThan(zero.dx));
      expect((forgot.dy - zero.dy).abs(), lessThan(1));
      expect((face.dy - zero.dy).abs(), lessThan(1));
      expect(find.text('Введите код'), findsOneWidget);
    });

    testWidgets('Face ID выключен: справа внизу пусто', (tester) async {
      await _pump(tester, 390, faceId: false);
      expect(faceIdKey, findsNothing);
    });

    testWidgets('после первой цифры значок Face ID заменяется на «Удалить»', (
      tester,
    ) async {
      await _pump(tester, 390);
      await tester.tap(digitKey('4'));
      await tester.pump();
      expect(faceIdKey, findsNothing);
      expect(deleteKey, findsOneWidget);
      await tester.tap(deleteKey);
      await tester.pump();
      expect(faceIdKey, findsOneWidget);
    });

    testWidgets('подписи для чтения с экрана', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, 390);
      for (final label in [
        '1',
        '2',
        '3',
        '4',
        '5',
        '6',
        '7',
        '8',
        '9',
        '0',
        'Face ID',
        'Забыли код?',
        'введено 0 из 5',
      ]) {
        expect(find.bySemanticsLabel(label), findsWidgets, reason: label);
      }
      await tester.tap(digitKey('4'));
      await tester.tap(digitKey('8'));
      await tester.pump();
      expect(find.bySemanticsLabel('Удалить'), findsWidgets);
      expect(find.bySemanticsLabel('введено 2 из 5'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('крупный шрифт: ничего не ломается, клавиши не меньше 44', (
      tester,
    ) async {
      await _pump(tester, 320, scale: 3.1176, height: 1400);
      expect(tester.takeException(), isNull);
      expect(_keySize(tester, '1').width, greaterThanOrEqualTo(64));
      final forgot = tester.getSize(
        find
            .byType(InkResponse)
            .evaluate()
            .map((e) => find.byWidget(e.widget))
            .first,
      );
      expect(forgot.width, greaterThanOrEqualTo(44));
    });
  });

  group('волна клавиш: время по константам', () {
    test('выезд: шаг 35 мс между клавишами, 500 мс на каждую', () {
      expect(keyEnterProgress(0, 0), 0);
      expect(keyEnterProgress(0, 250), closeTo(0.5, 1e-9));
      expect(keyEnterProgress(0, 500), 1);
      expect(keyEnterProgress(1, 35), 0);
      expect(keyEnterProgress(1, 285), closeTo(0.5, 1e-9));
      expect(keyEnterProgress(11, 11 * 35 + 500), 1);
      expect(keyEnterProgress(11, 11 * 35 - 1), 0);
      expect(keyWaveStartScale, 0.55);
    });

    test('уход: порядок обратный, шаг 25 мс, 400 мс на каждую', () {
      expect(keyExitProgress(11, 0), 0);
      expect(keyExitProgress(11, 200), closeTo(0.5, 1e-9));
      expect(keyExitProgress(11, 400), 1);
      expect(keyExitProgress(10, 25), 0);
      expect(keyExitProgress(10, 225), closeTo(0.5, 1e-9));
      expect(keyExitProgress(0, 11 * 25 + 400), 1);
      expect(
        keyExitProgress(0, 11 * 25 - 1),
        0,
        reason: 'первая клавиша уходит последней',
      );
    });
  });

  group('нажатие на клавишу: круглая подсветка', () {
    // Ключи и слои: у каждой круглой клавиши свой `InkResponse` с круглой формой, а нажатое состояние рисуется кругом, а не прямоугольным
    // слоем: при нажатии Material рисует обрезку по кругу и ни одного прямоугольника подсветки.
    Finder inkOf(Finder key) =>
        find.ancestor(of: key, matching: find.byType(InkResponse)).first;

    testWidgets('у каждой клавиши (цифры, «Удалить», Face ID) форма круг', (
      tester,
    ) async {
      await _pump(tester, 390);
      await tester.tap(digitKey('4'));
      await tester.pump();
      final keys = <String, Finder>{
        for (final d in '1234567890'.split('')) d: digitKey(d),
        'Удалить': deleteKey,
      };
      for (final entry in keys.entries) {
        final ink = tester.widget<InkResponse>(inkOf(entry.value));
        expect(ink.customBorder, isA<CircleBorder>(), reason: entry.key);
        expect(ink.highlightShape, BoxShape.circle, reason: entry.key);
        expect(ink.containedInkWell, isTrue, reason: entry.key);
        expect(ink.radius, closeTo(pinKeySizeFor(390) / 2, 0.01));
      }
      await tester.tap(deleteKey);
      await tester.pump();
      final face = tester.widget<InkResponse>(inkOf(faceIdKey));
      expect(face.customBorder, isA<CircleBorder>(), reason: 'Face ID');
      expect(face.highlightShape, BoxShape.circle, reason: 'Face ID');
    });

    for (final which in ['5', 'Удалить', 'Face ID']) {
      testWidgets(
        'нажатая клавиша «$which» рисует круг, без прямоугольного слоя',
        (tester) async {
          await _pump(tester, 390);
          if (which == 'Удалить') {
            await tester.tap(digitKey('4'));
            await tester.pump();
          }
          final key = switch (which) {
            '5' => digitKey('5'),
            'Удалить' => deleteKey,
            _ => faceIdKey,
          };
          final material = find
              .ancestor(of: key, matching: find.byType(Material))
              .first;
          final gesture = await tester.startGesture(tester.getCenter(key));
          await tester.pump(const Duration(milliseconds: 250));
          final box = tester.renderObject(material);
          final size = pinKeySizeFor(390);
          final center = Offset(size / 2, size / 2);
          // обрезка нажатого слоя: круг диаметром клавиши (центр внутри, углы квадрата вне, середины краёв внутри)
          expect(
            box,
            paints
              ..clipPath(
                pathMatcher: predicate<Path>(
                  (path) =>
                      path.contains(center) &&
                      path.contains(Offset(center.dx, 2)) &&
                      path.contains(Offset(2, center.dy)) &&
                      !path.contains(const Offset(3, 3)) &&
                      !path.contains(Offset(size - 3, size - 3)) &&
                      !path.contains(Offset(size - 3, 3)) &&
                      !path.contains(Offset(3, size - 3)),
                  'круг диаметром клавиши',
                ),
              )
              ..circle(),
          );
          await gesture.up();
          await tester.pump(const Duration(milliseconds: 400));
        },
      );
    }
  });
}
