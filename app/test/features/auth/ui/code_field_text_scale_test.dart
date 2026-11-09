import 'dart:io';
import 'dart:typed_data';

import 'package:app/features/auth/domain/activation_code.dart';
import 'package:app/features/auth/ui/code_field_scale.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/layout_checks.dart';
import 'code_screen_test.dart' show pumpScreen;

// Поле кода при крупном шрифте: код и подсказка целиком в одну строку на любой ширине и любом масштабе, а остальной текст
// экрана масштабируется по настройке пользователя, как раньше.

const String _title = 'Введите код активации';
const String _explanation =
    'Код выдаёт поддержка. Он действует 24 часа и подходит один раз.';
const double _maxIosScale =
    3.1176; // AX5, наибольший размер Dynamic Type на iOS (53 / 17)
const List<double> _widths = [320, 375, 402];
const List<double> _scales = [1.0, 2.0, 3.0, _maxIosScale];

/// Roboto из кэша Flutter SDK: шрифт по умолчанию в тестах (Ahem) даёт всем знакам одну ширину и не отличил бы широкий знак
/// от узкого. Нет шрифта — тест падает, а не пропускается.
Future<void> _loadRoboto() async {
  Directory? dir;
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) dir = Directory('$root/bin/cache/artifacts/material_fonts');
  if (dir == null || !dir.existsSync()) {
    var up = File(Platform.resolvedExecutable).parent;
    for (var i = 0; i < 8 && (dir == null || !dir.existsSync()); i++) {
      dir = Directory('${up.path}/artifacts/material_fonts');
      if (!dir.existsSync()) {
        dir = Directory('${up.path}/bin/cache/artifacts/material_fonts');
      }
      up = up.parent;
    }
  }
  final font = File('${dir!.path}/Roboto-Regular.ttf');
  if (!font.existsSync()) {
    fail(
      'не найден Roboto-Regular.ttf в кэше Flutter SDK (${dir.path}): тесты ширины поля кода без него бессмысленны',
    );
  }
  final bytes = font.readAsBytesSync();
  final loader = FontLoader('Roboto')
    ..addFont(Future.value(ByteData.sublistView(Uint8List.fromList(bytes))));
  await loader.load();
}

Future<void> _pump(
  WidgetTester tester, {
  required double width,
  required double scale,
}) async {
  tester.view.physicalSize = Size(width, 4000);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await pumpScreen(tester, AuthFixture(stored: null));
}

RenderParagraph _paragraph(String text) =>
    find
            .descendant(of: find.text(text), matching: find.byType(RichText))
            .evaluate()
            .first
            .renderObject!
        as RenderParagraph;

double _scaleOf(RenderParagraph p) => p.textScaler.scale(100) / 100;

double _fieldScale(WidgetTester tester) =>
    MediaQuery.textScalerOf(tester.element(find.byType(EditableText)))
        .scale(100) /
    100;

TextPainter _painter(String text, double scale) => TextPainter(
  text: TextSpan(
    text: text,
    style: Theme.of(
      // любой элемент экрана: нужен только Theme
      (WidgetsBinding.instance.rootElement)!,
    ).textTheme.bodyLarge!.merge(codeFieldStyle),
  ),
  textDirection: TextDirection.ltr,
  textScaler: TextScaler.linear(scale),
)..layout();

void main() {
  setUpAll(_loadRoboto);

  group('поле кода: на любой ширине и масштабе', () {
    for (final width in _widths) {
      for (final scale in _scales) {
        testWidgets('ширина $width, масштаб $scale', (tester) async {
          await _pump(tester, width: width, scale: scale);
          final where = 'ширина $width, масштаб $scale';

          // подсказка в пустом поле: одна строка, без многоточия, в пределах поля
          expectNothingClipped(tester, width, skipLimits: {codeFieldHint});
          expectOneLineNotTruncated(codeFieldHint);
          final hint = _paragraph(codeFieldHint);
          final hintRect = MatrixUtils.transformRect(
            hint.getTransformTo(null),
            Offset.zero & hint.size,
          );
          final fieldRect = tester.getRect(find.byType(TextField));
          expect(
            hintRect.left,
            greaterThanOrEqualTo(fieldRect.left),
            reason: where,
          );
          expect(
            hintRect.right,
            lessThanOrEqualTo(fieldRect.right),
            reason: where,
          );

          // самый широкий код, который может ввести пользователь: целиком, без прокрутки внутри поля
          await tester.enterText(find.byType(TextField), 'WWWW-WWWW-WWWW');
          await tester.pump();
          final editable = tester.state<EditableTextState>(
            find.byType(EditableText),
          );
          expect(editable.widget.controller.text.length, 14, reason: where);
          expect(
            editable.renderEditable.maxScrollExtent,
            0,
            reason: 'самый широкий код не помещается в поле ($where)',
          );

          // подсказка и набранный код: один стиль и один масштаб
          expect(editable.widget.style.fontSize, codeFieldStyle.fontSize);
          expect(
            editable.widget.style.letterSpacing,
            codeFieldStyle.letterSpacing,
          );
          final hintWidget = tester.widget<Text>(find.text(codeFieldHint));
          expect(hintWidget.style!.fontSize, codeFieldStyle.fontSize);
          expect(hintWidget.style!.letterSpacing, codeFieldStyle.letterSpacing);
          expect(
            _scaleOf(hint),
            closeTo(_fieldScale(tester), 1e-9),
            reason: where,
          );
          expect(
            _fieldScale(tester),
            lessThanOrEqualTo(scale + 1e-9),
            reason: where,
          );
        });
      }
    }
  });

  group('остальной текст экрана масштабируется как раньше', () {
    for (final width in _widths) {
      for (final scale in _scales) {
        testWidgets('ширина $width, масштаб $scale', (tester) async {
          await _pump(tester, width: width, scale: scale);
          for (final text in [_title, _explanation, 'Войти']) {
            expect(
              _scaleOf(_paragraph(text)),
              closeTo(scale, 1e-9),
              reason: '«$text» зажат (ширина $width, масштаб $scale)',
            );
          }
        });
      }
    }
  });

  group('масштаб поля не меньше, чем нужно', () {
    testWidgets('места хватает: масштаб пользователя без изменений', (
      tester,
    ) async {
      await _pump(tester, width: 500, scale: 1.0);
      expect(_fieldScale(tester), 1.0);
      await _pump(tester, width: 500, scale: 1.2);
      expect(_fieldScale(tester), closeTo(1.2, 1e-9));
    });

    for (final width in _widths) {
      for (final scale in _scales) {
        testWidgets('ширина $width, масштаб $scale: зажато ровно до границы', (
          tester,
        ) async {
          await _pump(tester, width: width, scale: scale);
          final fieldScale = _fieldScale(tester);
          if ((fieldScale - scale).abs() < 1e-9) {
            return; // уместилось без зажима
          }
          // независимо от кода приложения: самый широкий знак алфавита, при масштабе поля строка занимает почти всю ширину
          var widest = activationCodeAlphabet[0];
          var widestWidth = 0.0;
          for (final rune in activationCodeAlphabet.runes) {
            final p = _painter(String.fromCharCode(rune), 1);
            if (p.width > widestWidth) {
              widest = String.fromCharCode(rune);
              widestWidth = p.width;
            }
          }
          final code = '${widest * 4}-${widest * 4}-${widest * 4}';
          final available = tester.getSize(find.byType(EditableText)).width;
          final used = _painter(code, fieldScale).width;
          expect(used, lessThanOrEqualTo(available), reason: 'не помещается');
          expect(
            available - used,
            lessThan(8),
            reason:
                'поле зажато сильнее, чем нужно: свободно ${available - used} pt',
          );
        });
      }
    }

    testWidgets('текстовая область уже поля на 2 × codeFieldTextInset', (
      tester,
    ) async {
      await _pump(tester, width: 402, scale: 1.0);
      expect(
        tester.getSize(find.byType(TextField)).width -
            tester.getSize(find.byType(EditableText)).width,
        2 * codeFieldTextInset,
      );
    });
  });

  group('codeFieldTextScaler', () {
    final style = ThemeData().textTheme.bodyLarge!.merge(codeFieldStyle);

    test('помещается: возвращает масштаб пользователя', () {
      final user = TextScaler.linear(1.1);
      expect(
        codeFieldTextScaler(style: style, userScaler: user, fieldWidth: 600),
        same(user),
      );
    });

    test(
      'не помещается: масштаб меньше пользовательского и не больше предела',
      () {
        final scaler = codeFieldTextScaler(
          style: style,
          userScaler: TextScaler.linear(3),
          fieldWidth: 300,
        );
        final scale = scaler.scale(100) / 100;
        expect(scale, lessThan(3));
        expect(scale, greaterThanOrEqualTo(0.25));
      },
    );

    test('нелепо узкое поле: масштаб не падает ниже предела', () {
      final scaler = codeFieldTextScaler(
        style: style,
        userScaler: TextScaler.linear(1),
        fieldWidth: 10,
      );
      expect(scaler.scale(100) / 100, 0.25);
    });

    test('самая широкая строка — код из самого широкого знака алфавита или подсказка', () {
      final text = widestCodeText(style);
      for (final rune in activationCodeAlphabet.runes) {
        final c = String.fromCharCode(rune);
        final candidate = '${c * 4}-${c * 4}-${c * 4}';
        final a = TextPainter(
          text: TextSpan(text: candidate, style: style),
          textDirection: TextDirection.ltr,
        )..layout();
        final b = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: TextDirection.ltr,
        )..layout();
        expect(b.width, greaterThanOrEqualTo(a.width - 1e-6), reason: c);
      }
    });
  });
}
