import 'dart:math' as math;

import 'package:app/app/brand/face_id_icon.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/auth/ui/intro/intro_layer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/intro_harness.dart';
import '../support/pin_ui.dart';
import '../support/roboto.dart';

// Клавиатура экрана приветствия по эталону 8Е (8Ж, пункт 2): подпись сверху 302 / 844 высоты, точки 333 / 844, верх клавиш 377 / 844,
// клавиши 83 pt, шаг по горизонтали 23, по вертикали 13; размеры × min(ширина / 390, высота / 844). Блок позиционируется долями высоты
// СВЕРХУ (не прижат к низу) и не сжимается, пока помещается; сжатие только на низких экранах. Допуск 2 pt относительно эталона.

const double _tol = 1;

Future<IntroApp> _show(
  WidgetTester tester,
  Size size, {
  bool faceId = false,
  double safeBottom = 0,
  String name = 'Ибрагим',
  double textScale = 1,
}) async {
  final f = AuthFixture(faceId: faceId);
  f.names.value = name;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  if (faceId) f.faceIdReturns([UnlockResult.cancelled]);
  final app = await pumpIntroApp(tester, fixture: f);
  tester.view.physicalSize = size;
  if (safeBottom > 0) {
    tester.view.padding = FakeViewPadding(bottom: safeBottom);
    tester.view.viewPadding = FakeViewPadding(bottom: safeBottom);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
  }
  await app.cubit.start();
  await until(tester, find.byKey(introKeyboardKey), maxMs: 6000);
  await tester.pump(const Duration(milliseconds: 2200));
  return app;
}

Rect _keyRect(WidgetTester tester, String digit) => tester.getRect(
  find.ancestor(of: digitKey(digit), matching: find.byType(SizedBox)).first,
);

void main() {
  setUpAll(() async {
    await loadRoboto();
    registerFallbackValue('');
  });

  for (final size in const [Size(390, 844), Size(402, 874), Size(430, 932)]) {
    final kx = size.width / 390;
    final ky = size.height / 844;
    final k = math.min(kx, ky);
    final name = '${size.width.toInt()} × ${size.height.toInt()}';
    // верхи по долям высоты, но блок клавиш: от верха подписи на 112 × k (414 − 302 = 112 при эталонном экране)
    final titleTop = 302 / 844 * size.height;

    group(name, () {
      testWidgets(
        'подпись, точки, подсказка, верх клавиш и диаметр клавиши по эталону (допуск 1 pt)',
        (tester) async {
          await _show(tester, size);
          final title = tester.getTopLeft(find.text('Введите код'));
          final dot0 = tester.getRect(
            find.byKey(const ValueKey('pin-dot-empty-0')),
          );
          final one = _keyRect(tester, '1');
          expect(title.dy, closeTo(titleTop, _tol), reason: 'верх подписи');
          expect(
            dot0.top,
            closeTo(titleTop + 31 * k, _tol),
            reason: 'верх точек',
          );
          expect(
            one.top,
            closeTo(titleTop + 112 * k, _tol),
            reason: 'верх клавиш',
          );
          expect(one.width, closeTo(70 * k, _tol), reason: 'диаметр клавиши');
          expect(one.height, closeTo(70 * k, _tol));
          expect(title.dx, closeTo(31 * kx, _tol));
          expect(dot0.left, closeTo(31 * kx, _tol));
          expect(dot0.width, closeTo(18 * k, _tol));
          final dot1 = tester.getRect(
            find.byKey(const ValueKey('pin-dot-empty-1')),
          );
          expect(dot1.left - dot0.right, closeTo(13 * k, _tol));
          final digit = tester.widget<Text>(
            find.descendant(
              of: find.byKey(introKeyboardKey),
              matching: find.text('5'),
            ),
          );
          expect(digit.style!.fontSize, closeTo(30 * k * 70 / 83, 0.5));
        },
      );

      testWidgets(
        'шаги между клавишами 90 и 82 (зазоры 20 и 12), блок клавиш по центру ширины, клавиатура не сжата',
        (tester) async {
          await _show(tester, size);
          final one = _keyRect(tester, '1');
          final two = _keyRect(tester, '2');
          final three = _keyRect(tester, '3');
          final four = _keyRect(tester, '4');
          final zero = _keyRect(tester, '0');
          expect(
            two.left - one.left,
            closeTo(90 * k, _tol),
            reason: 'шаг по горизонтали',
          );
          expect(
            four.top - one.top,
            closeTo(82 * k, _tol),
            reason: 'шаг по вертикали',
          );
          expect(
            one.left,
            closeTo(size.width / 2 - 125 * k, _tol),
            reason: 'слева (390 − 250) / 2',
          );
          expect((one.left + three.right) / 2, closeTo(size.width / 2, _tol));
          expect(zero.center.dx, closeTo(size.width / 2, _tol));
          // нижний край последнего ряда: 414 + 4 × 70 + 3 × 12 = 730 (в долях k от верха подписи)
          expect(zero.bottom, closeTo(titleTop + (112 + 280 + 36) * k, _tol));
          expect(
            find.ancestor(of: digitKey('5'), matching: find.byType(FittedBox)),
            findsNothing,
            reason: 'клавиши не под FittedBox',
          );
        },
      );

      testWidgets(
        'нет пересечений со словами, подписью, точками и подсказкой; нижний край выше безопасной зоны',
        (tester) async {
          await _show(tester, size, safeBottom: 34);
          final words = tester.getRect(find.byKey(introWordsKey));
          final title = tester.getRect(find.byKey(const ValueKey('pin-title')));
          final dots = Rect.fromPoints(
            tester.getTopLeft(find.byKey(const ValueKey('pin-dot-empty-0'))),
            tester.getBottomRight(
              find.byKey(const ValueKey('pin-dot-empty-4')),
            ),
          );
          // подсказка резервируется заранее: её место (верх 360 / размер 14) между точками и клавишами
          final hintTop = titleTop + 58 * k;
          final hint = Rect.fromLTWH(31 * kx, hintTop, 200 * k, 14 * k);
          final keys = [
            for (final d in '0123456789'.split('')) _keyRect(tester, d),
          ];
          expect(
            words.bottom,
            lessThanOrEqualTo(title.top + 0.5),
            reason: 'слова выше подписи',
          );
          expect(
            title.bottom,
            lessThanOrEqualTo(dots.top + 0.5),
            reason: 'подпись выше точек',
          );
          expect(
            dots.bottom,
            lessThanOrEqualTo(hint.top + 0.5),
            reason: 'точки выше подсказки',
          );
          for (final key in keys) {
            expect(key.overlaps(words), isFalse);
            expect(key.overlaps(title), isFalse);
            expect(key.overlaps(dots), isFalse);
            expect(
              key.overlaps(hint),
              isFalse,
              reason: 'подсказка выше клавиш',
            );
            expect(key.bottom, lessThanOrEqualTo(size.height - 34));
          }
        },
      );

      testWidgets(
        '«Забыли код?» слева, 0 по центру, значок Face ID справа в нижнем ряду',
        (tester) async {
          await _show(tester, size, faceId: true);
          final zero = _keyRect(tester, '0');
          final forgot = tester.getCenter(find.text('Забыли код?'));
          final face = tester.getCenter(find.byType(FaceIdIcon));
          expect((forgot.dy - zero.center.dy).abs(), lessThan(zero.height / 2));
          expect((face.dy - zero.center.dy).abs(), lessThan(zero.height / 2));
          expect(forgot.dx, lessThan(zero.left));
          expect(face.dx, greaterThan(zero.right));
        },
      );
    });
  }

  group('низкие экраны: блок помещается над нижней безопасной зоной', () {
    for (final size in const [Size(320, 568), Size(375, 667)]) {
      testWidgets('${size.width.toInt()} × ${size.height.toInt()}', (
        tester,
      ) async {
        await _show(tester, size, safeBottom: 20);
        final k = math.min(size.width / 390, size.height / 844);
        final one = _keyRect(tester, '1');
        expect(one.width, lessThanOrEqualTo(70 * k + _tol));
        expect(one.width, greaterThanOrEqualTo(40));
        expect(
          _keyRect(tester, '0').bottom,
          lessThanOrEqualTo(size.height - 20),
        );
        final words = tester.getRect(find.byKey(introWordsKey));
        final title = tester.getRect(find.byKey(const ValueKey('pin-title')));
        expect(words.bottom, lessThanOrEqualTo(title.top + 0.5));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'не помещается: сначала сжимается вертикальный зазор, клавиши полного размера; потом клавиши',
      (tester) async {
        await _show(tester, const Size(320, 568), safeBottom: 20);
        final k = 568 / 844;
        final roomy = _keyRect(tester, '4').top - _keyRect(tester, '1').bottom;
        expect(roomy, closeTo(12 * k, _tol));
        await _show(tester, const Size(320, 568), safeBottom: 70);
        final gap = _keyRect(tester, '4').top - _keyRect(tester, '1').bottom;
        expect(gap, lessThan(roomy), reason: 'зазор сжат');
        expect(
          _keyRect(tester, '1').width,
          closeTo(70 * k, _tol),
          reason: 'клавиши ещё полного размера',
        );
        await _show(tester, const Size(320, 568), safeBottom: 110);
        expect(
          _keyRect(tester, '1').width,
          lessThan(70 * k - 1),
          reason: 'теперь сжаты и клавиши',
        );
        expect(_keyRect(tester, '0').bottom, lessThanOrEqualTo(568 - 110));
      },
    );
  });

  testWidgets(
    'низкий экран, крупный шрифт и длинное имя: блок сжимается до нижней безопасной зоны и не заезжает на слова',
    (tester) async {
      await _show(
        tester,
        const Size(320, 568),
        safeBottom: 40,
        name: 'Константин-Александр Мустафаевич',
        textScale: 1.3,
      );
      expect(_keyRect(tester, '0').bottom, lessThanOrEqualTo(568 - 40));
      final words = tester.getRect(find.byKey(introWordsKey));
      final title = tester.getRect(find.byKey(const ValueKey('pin-title')));
      expect(words.bottom, lessThanOrEqualTo(title.top + 0.5));
      expect(_keyRect(tester, '1').width, greaterThanOrEqualTo(40));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'без имени (одна строка слов): нижняя безопасная зона тоже учтена',
    (tester) async {
      await _show(tester, const Size(320, 568), safeBottom: 80, name: '');
      expect(_keyRect(tester, '0').bottom, lessThanOrEqualTo(568 - 80));
    },
  );
}
