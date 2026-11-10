import 'package:flutter/material.dart';

import '../domain/activation_code.dart';

/// Стиль текста поля кода: набранный код и подсказка используют один и тот же (подсказка берёт его через `hintStyle`).
const TextStyle codeFieldStyle = TextStyle(
  fontSize: 22,
  letterSpacing: 2,
  height: 1.1, // строка 24 + отступы 2 × 16: поле высотой 56, как в макете
);

/// Подсказка в пустом поле.
const String codeFieldHint = 'XXXX-XXXX-XXXX';

/// Внутренние отступы поля (как были у Material по умолчанию; заданы явно, чтобы расчёт ширины не зависел от умолчаний).
const EdgeInsets codeFieldContentPadding = EdgeInsets.symmetric(
  horizontal: 12,
  vertical: 16,
);

/// Расстояние от края поля до текста слева и справа: 12 из [codeFieldContentPadding] плюс зазор рамки, который Material
/// добавляет сам (проверено тестом по измеренной ширине текстовой области).
const double codeFieldTextInset = 16;

// Курсор в конце текста (ширина 2) и его поле (1) плюс запас на округление: без них самый широкий код всё равно прокручивался бы.
const double _caretReserve = 4;

// Нижний предел масштаба на случай нелепо узкого экрана: меньше текст нечитаем, лучше дать полю прокручиваться.
const double _minScale = 0.25;

double _width(String text, TextStyle style, TextScaler scaler) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// Самая широкая строка, которая может оказаться в поле: подсказка и код из самого широкого знака алфавита
/// (знаки алфавита отличаются шириной, а проверяться должен любой код).
String widestCodeText(TextStyle style) {
  var widest = activationCodeAlphabet[0];
  var widestWidth = 0.0;
  for (final rune in activationCodeAlphabet.runes) {
    final char = String.fromCharCode(rune);
    final width = _width(char, style, TextScaler.noScaling);
    if (width > widestWidth) {
      widest = char;
      widestWidth = width;
    }
  }
  final group = widest * 4;
  final worst = '$group-$group-$group';
  return _width(worst, style, TextScaler.noScaling) >=
          _width(codeFieldHint, style, TextScaler.noScaling)
      ? worst
      : codeFieldHint;
}

/// Масштаб текста для поля кода: масштаб пользователя, если самая широкая строка при нём помещается в поле шириной
/// [fieldWidth], иначе меньший, при котором она помещается ровно. Нужен только полю: остальной текст экрана идёт по
/// масштабу пользователя. [style] — итоговый стиль текста поля (со всеми наследуемыми полями). Ширина строки линейна по
/// размеру шрифта (межзнаковый интервал не масштабируется), поэтому предел считается по двум замерам, а не подбором.
TextScaler codeFieldTextScaler({
  required TextStyle style,
  required TextScaler userScaler,
  required double fieldWidth,
}) {
  final fontSize = style.fontSize!;
  final spacing = style.letterSpacing ?? 0;
  final text = widestCodeText(style);
  final available = fieldWidth - 2 * codeFieldTextInset - _caretReserve;
  if (_width(text, style, userScaler) <= available) return userScaler;

  final spacings = spacing * text.length;
  final perPixel =
      (_width(text, style, TextScaler.noScaling) - spacings) / fontSize;
  if (perPixel <= 0) return userScaler;
  final fits = (available - spacings) / perPixel / fontSize;
  final user = userScaler.scale(fontSize) / fontSize;
  return TextScaler.linear(fits.clamp(_minScale, user));
}
