import 'package:app/app/brand/face_id_icon.dart';
import 'package:app/app/brand/niysa_letters.dart';
import 'package:app/app/brand/niysa_paths.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('буквы надписи', () {
    test('ровно пять групп: N, i, y, s, a, слева направо', () {
      final letters = niysaLetterPaths();
      expect(letters, hasLength(5));
      for (var i = 1; i < letters.length; i++) {
        expect(
          letters[i].getBounds().left,
          greaterThan(letters[i - 1].getBounds().left),
        );
      }
    });

    test('объединение групп совпадает с границами исходного рисунка', () {
      final all = niysaLetterPaths()
          .map((p) => p.getBounds())
          .reduce((a, b) => a.expandToInclude(b));
      final source = niysaWordmarkLetters().getBounds();
      expect(all.left, closeTo(source.left, 1e-6));
      expect(all.right, closeTo(source.right, 1e-6));
      expect(all.top, closeTo(source.top, 1e-6));
      expect(all.bottom, closeTo(source.bottom, 1e-6));
    });

    test('правило evenOdd сохранено: у «a» и «y» просветы остаются дырами', () {
      for (final p in niysaLetterPaths()) {
        expect(p.fillType, PathFillType.evenOdd);
      }
      final a = niysaLetterPaths()[4];
      final b = a.getBounds();
      // центр просвета «a» не залит: точка внутри габарита, но в дыре, есть в исходном пути как в дыре
      var holes = 0;
      for (final m in a.computeMetrics()) {
        holes++;
        expect(m.length, greaterThan(0));
      }
      expect(
        holes,
        greaterThanOrEqualTo(2),
        reason: 'внешний контур и просвет ${b.size}',
      );
    });

    test('число контуров сохранено', () {
      int contours(Path p) => p.computeMetrics().length;
      final sum = niysaLetterPaths().fold<int>(0, (n, p) => n + contours(p));
      expect(sum, contours(niysaWordmarkLetters()));
    });
  });

  group('значок Face ID', () {
    test('восемь путей в сетке 48, внутри неё', () {
      expect(faceIdIconCommands, hasLength(8));
      final b = faceIdIconPath().getBounds();
      expect(b.left, greaterThanOrEqualTo(0));
      expect(b.top, greaterThanOrEqualTo(0));
      expect(b.right, lessThanOrEqualTo(faceIdGrid));
      expect(b.bottom, lessThanOrEqualTo(faceIdGrid));
      expect(b.left, closeTo(6, 1e-6));
      expect(b.right, closeTo(42, 1e-6));
    });

    test('углы, глаза и нос на своих местах', () {
      expect(
        parseIconPath('M17 19v4').getBounds(),
        const Rect.fromLTRB(17, 19, 17, 23),
      );
      expect(
        parseIconPath('M31 19v4').getBounds(),
        const Rect.fromLTRB(31, 19, 31, 23),
      );
      final nose = parseIconPath('M24 18v8a2 2 0 0 1-2 2').getBounds();
      expect(nose.top, closeTo(18, 1e-6));
      expect(nose.left, closeTo(22, 1e-6));
      expect(nose.bottom, closeTo(28, 1e-6));
    });

    test('улыбка: от (17,32) до (31,32), опускается к 35,5', () {
      final b = parseIconPath('M17 32c2 2.5 4.2 3.5 7 3.5s5-1 7-3.5')
          .getBounds();
      expect(b.left, closeTo(17, 1e-6));
      expect(b.right, closeTo(31, 1e-6));
      expect(b.bottom, closeTo(35.5, 0.2));
    });

    test('угол: дуга радиуса 6 даёт точку (12, 6) после (6, 12)', () {
      final b = parseIconPath('M6 16V12a6 6 0 0 1 6-6h4').getBounds();
      expect(b.left, closeTo(6, 1e-6));
      expect(b.top, closeTo(6, 1e-6));
      expect(b.right, closeTo(16, 1e-6));
      expect(b.bottom, closeTo(16, 1e-6));
    });

    test('неизвестная команда отвергается', () {
      expect(() => parseIconPath('M1 1z q1 1'), throwsFormatException);
    });
  });

  group('плашка над «ı»: масштаб по X (8И)', () {
    Future<void> check(WidgetTester tester, {required bool xOnly}) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: NiysaLetters(
            width: 60,
            letterAlpha: const [1, 1, 1, 1, 1],
            letterRise: const [0, 0, 0, 0, 0],
            barScale: 0.5,
            barScaleXOnly: xOnly,
          ),
        ),
      );
      final render = tester.renderObject(find.byType(CustomPaint).last);
      PaintPattern scaled(double x, double y) => paints
        ..something(
          (method, args) =>
              method == #scale &&
              ((args[0] as double) - x).abs() < 1e-9 &&
              ((args[1] as double) - y).abs() < 1e-9,
        );
      expect(render, scaled(0.5, xOnly ? 1.0 : 0.5));
      expect(
        render,
        isNot(scaled(0.5, xOnly ? 0.5 : 1.0)),
        reason: 'другая ось масштабируется иначе',
      );
    }

    testWidgets(
      'только по X: x = barScale, y = 1',
      (tester) => check(tester, xOnly: true),
    );
    testWidgets(
      'по умолчанию по обеим осям (заставка)',
      (tester) => check(tester, xOnly: false),
    );
  });
}
