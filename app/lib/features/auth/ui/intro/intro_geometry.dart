import 'dart:math' as math;

import 'package:flutter/animation.dart' show Curves;
import 'package:flutter/painting.dart';

import '../../../../app/brand/brand_motion.dart';

// Геометрия экрана приветствия и разблокировки (8Е). Числа эталона заданы для экрана 390 × 844 (`brand_motion.dart`); положение берётся
// ДОЛЯМИ ширины и высоты, размеры (эмблема, шрифты) масштабируются на min(ширина / 390, высота / 844): на маленьком экране эмблема
// и слова уменьшаются вместе с остальным, а под клавиатуру остаётся место.

/// Как имя укладывается в ширину строки: размер шрифта и число строк (1 или 2).
typedef NameFit = ({double fontSize, int lines});

/// Подбирает размер и число строк для [text] стилем [style] при ширине [maxWidth] (в логических пикселях, с учётом [textScaler]):
/// влезает — как есть; шире — шрифт сжимается до [minScale] от исходного; всё равно шире — перенос на две строки на сжатом размере
/// (третья строка обрезается многоточием, это крайний случай).
NameFit fitName(
  String text,
  TextStyle style,
  double maxWidth, {
  TextScaler textScaler = TextScaler.noScaling,
  double minScale = greetingNameMinScale,
}) {
  final base = style.fontSize ?? greetingLine2Size;
  if (text.isEmpty || maxWidth <= 0) return (fontSize: base, lines: 1);
  double widthAt(double size) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: style.copyWith(fontSize: size),
      ),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    final w = painter.width;
    painter.dispose();
    return w;
  }

  final natural = widthAt(base);
  if (natural <= maxWidth) return (fontSize: base, lines: 1);
  final shrunk = base * maxWidth / natural;
  if (shrunk >= base * minScale) return (fontSize: shrunk, lines: 1);
  return (fontSize: base * minScale, lines: 2);
}

/// Геометрия экрана приветствия для [size], в координатах слоя.
class IntroGeometry {
  IntroGeometry._({
    required this.scale,
    required this.emblem,
    required this.emblemCorner,
    required this.left,
    required this.line1Top,
    required this.line1Size,
    required this.line2Top,
    required this.line2Size,
    required this.textWidth,
    required this.textBottom,
    required this.keyboardTop,
    required this.padScale,
    required this.padTitleTop,
    required this.padDotsTop,
    required this.padHintTop,
    required this.padKeysTop,
    required this.padKeysBottom,
    required this.padKeySize,
    required this.padKeyGapX,
    required this.padKeyGapY,
    required this.padTitleSize,
    required this.padHintSize,
    required this.padDotSize,
    required this.padDotGap,
  });

  /// [textScale] — во сколько раз пользовательский шрифт увеличивает слова (не больше предела `CappedScale`); [line2Size] — уже
  /// подобранный размер имени и [line2Lines] — число его строк (см. [fitName]), по умолчанию как в эталоне; [safeTop] — не
  /// выше этого эмблема не ставится.
  factory IntroGeometry.of(
    Size size, {
    double textScale = 1,
    double? line2Size,
    int line2Lines = 1,
    double safeTop = 0,
    double safeBottom = 0,
  }) {
    final kx = size.width / introRefWidth;
    final ky = size.height / introRefHeight;
    final k = math.min(kx, ky);
    final emblemSide = emblemSize * k;
    final left = emblemLeft * kx;
    final emblemTopY = math.max(
      emblemTop / introRefHeight * size.height,
      safeTop + 8 * k,
    );
    final line1 = greetingLine1Size * k;
    final line2 = line2Size ?? greetingLine2Size * k;
    final line1Top = math.max(
      greetingLine1Top / introRefHeight * size.height,
      emblemTopY + emblemSide + 8 * k,
    );
    final line2Top = line1Top + greetingLine1Height * line1 * textScale;
    final bottom =
        line2Top + greetingLine2Height * line2 * textScale * line2Lines;
    // Блок кода: верх долей высоты (как в эталоне), но не выше слов; размеры по k. Если блок не помещается до нижней безопасной зоны
    // (низкий экран или слова заняли место), сначала сжимается вертикальный зазор между рядами (до минимума), потом клавиши.
    final keyboardTop = bottom + greetingKeyboardGap * k;
    final padTop = math.max(
      introPadTitleTop / introRefHeight * size.height,
      keyboardTop,
    );
    const head = introPadKeysTop - introPadTitleTop;
    const rows = 4 * introPadKeySize;
    const fullRef = head + rows + 3 * introPadKeyGapY;
    const minRef = head + rows + 3 * introPadKeyGapYMin;
    final room = size.height - safeBottom - introPadBottomMargin - padTop;
    double p;
    double gapY;
    if (room >= fullRef * k) {
      p = k;
      gapY = introPadKeyGapY * k;
    } else if (room >= (minRef) * k) {
      // хватает сжатия вертикального зазора: клавиши остаются полного размера
      p = k;
      gapY = (room - (head + rows) * k) / 3;
    } else {
      p = math.max(0.5, math.min(k, room / minRef));
      gapY = introPadKeyGapYMin * p;
    }
    return IntroGeometry._(
      scale: k,
      padScale: p,
      padTitleTop: padTop,
      padDotsTop: padTop + (introPadDotsTop - introPadTitleTop) * p,
      padHintTop: padTop + (introPadHintTop - introPadTitleTop) * p,
      padKeysTop: padTop + head * p,
      padKeysBottom: padTop + (head + rows) * p + 3 * gapY,
      padKeySize: introPadKeySize * p,
      padKeyGapX: introPadKeyGapX * p,
      padKeyGapY: gapY,
      padTitleSize: introPadTitleSize * p,
      padHintSize: introPadHintSize * p,
      padDotSize: introPadDotSize * p,
      padDotGap: introPadDotGap * p,
      emblem: Rect.fromLTWH(left, emblemTopY, emblemSide, emblemSide),
      emblemCorner: emblemRadius * k,
      left: left,
      line1Top: line1Top,
      line1Size: line1,
      line2Top: line2Top,
      line2Size: line2,
      textWidth: size.width - 2 * left,
      textBottom: bottom,
      keyboardTop: keyboardTop,
    );
  }

  /// Масштаб размеров относительно эталонного экрана.
  final double scale;

  /// Эмблема: прямоугольник и радиус скругления.
  final Rect emblem;
  final double emblemCorner;

  /// Слева и ширина, в которую укладываются слова (поля слева и справа одинаковые).
  final double left;
  final double textWidth;

  /// Верх и размер первой строки, верх и размер второй (имя).
  final double line1Top;
  final double line1Size;
  final double line2Top;
  final double line2Size;

  /// Блок кода: масштаб его размеров (min(k, остаток экрана / высота блока)), верх подписи, точек и первого ряда клавиш, низ
  /// последнего ряда, диаметр клавиши, шаги между клавишами, размер подписи, диаметр точки и шаг между точками.
  final double padScale;
  final double padTitleTop;
  final double padDotsTop;
  final double padHintTop;
  final double padKeysTop;
  final double padKeysBottom;
  final double padKeySize;
  final double padKeyGapX;
  final double padKeyGapY;
  final double padTitleSize;
  final double padHintSize;
  final double padDotSize;
  final double padDotGap;

  /// Низ слов и верх клавиатуры (ниже слов на [greetingKeyboardGap]); клавиатура помещается в остаток экрана (масштабируется).
  final double textBottom;
  final double keyboardTop;
}

/// Доля (0…1) появления буквы [index] строки [line] (0 или 1) на [elapsed] от начала приветствия: старт строки, шаг по буквам,
/// [greetingLetterDuration], замедление в конце (ease-out cubic).
double greetingLetterAt(int line, int index, Duration elapsed) {
  final delay = line == 0 ? greetingLine1Delay : greetingLine2Delay;
  final step = line == 0 ? greetingLine1Step : greetingLine2Step;
  final q =
      ((elapsed - delay - step * index).inMicroseconds /
              greetingLetterDuration.inMicroseconds)
          .clamp(0.0, 1.0);
  return Curves.easeOutCubic.transform(q);
}

/// Когда кончит появляться последняя из [length] букв строки [line] (от начала приветствия).
Duration greetingLineEnd(int line, int length) {
  final delay = line == 0 ? greetingLine1Delay : greetingLine2Delay;
  final step = line == 0 ? greetingLine1Step : greetingLine2Step;
  return delay + step * math.max(0, length - 1) + greetingLetterDuration;
}

/// Когда кончит появляться последняя буква двух строк с [length1] и [length2] буквами (от начала приветствия).
Duration greetingLettersEnd(int length1, int length2) {
  final end1 = greetingLineEnd(0, length1);
  final end2 = greetingLineEnd(1, length2);
  return end1 > end2 ? end1 : end2;
}

/// Появление эмблемы на [elapsed]: прозрачность (линейно), масштаб (от [emblemScaleFrom] кривой с перелётом) и размытие (pt).
({double alpha, double scale, double blur}) emblemAt(Duration elapsed) {
  final q = (elapsed.inMicroseconds / emblemInDuration.inMicroseconds).clamp(
    0.0,
    1.0,
  );
  return (
    alpha: q,
    scale:
        emblemScaleFrom + (1 - emblemScaleFrom) * emblemScaleCurve.transform(q),
    blur: emblemBlurFrom * (1 - q),
  );
}
