import 'dart:ui' show BoxHeightStyle;

import 'package:flutter/material.dart';

import '../../../../app/brand/brand_motion.dart';
import '../../../../app/theme.dart';
import 'intro_geometry.dart';

/// Строка приветствия. Без [elapsed] (движения нет или всё уже появилось) это обычный `Text`. С [elapsed] буквы появляются по
/// одной (8Е, вариант 1): прозрачность 0 → 1, подъём [greetingLetterRise] → 0 и размытие [greetingLetterBlur] → 0 за
/// [greetingLetterDuration], старт и шаг строки из `brand_motion.dart` (`greetingLetterAt`).
///
/// Дёшево: фильтров на букву нет (ни `ImageFiltered`, ни `saveLayer`): строка рисуется одним `CustomPaint`, у каждой буквы,
/// которая ещё в пути, свой `Paint` с мягким размытием маски (`MaskFilter.blur`), а уже появившиеся буквы рисуются кэшированными
/// `TextPainter` без размытия. Настоящий `Text` лежит под рисунком невидимым (нулевая прозрачность): он задаёт размер строки и
/// остаётся в дереве для тестов и чтения с экрана (подпись всё равно читает родитель).
class GreetingLine extends StatefulWidget {
  const GreetingLine({
    super.key,
    required this.text,
    required this.style,
    required this.line,
    this.maxLines = 1,
    this.elapsed,
  });

  final String text;

  /// Стиль с готовыми размером, весом, высотой строки и цветом.
  final TextStyle style;

  /// 0 — первая строка, 1 — вторая (имя): от неё зависят старт и шаг букв.
  final int line;
  final int maxLines;

  /// Время от начала приветствия; `null` — без побуквенного движения.
  final Duration? elapsed;

  @override
  State<GreetingLine> createState() => _GreetingLineState();
}

class _GreetingLineState extends State<GreetingLine> {
  _LineLayout? _layout;

  @override
  void dispose() {
    _layout?.dispose();
    super.dispose();
  }

  Widget _plain(BuildContext context) => Text(
    widget.text,
    maxLines: widget.maxLines,
    softWrap: widget.maxLines > 1,
    overflow: TextOverflow.ellipsis,
    style: widget.style,
  );

  @override
  Widget build(BuildContext context) {
    final elapsed = widget.elapsed;
    final end = greetingLineEnd(widget.line, widget.text.runes.length);
    if (elapsed == null || elapsed >= end) return _plain(context);
    final scaler = MediaQuery.textScalerOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : double.infinity;
        final layout = _layout = _LineLayout.reuse(
          _layout,
          widget.text,
          widget.style,
          widget.maxLines,
          maxWidth,
          scaler,
        );
        return Stack(
          children: [
            Opacity(opacity: 0, child: _plain(context)),
            Positioned.fill(
              child: CustomPaint(
                painter: _LettersPainter(layout, widget.line, elapsed),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Раскладка строки: полный `TextPainter` (положения букв) и кэш обычных (уже появившихся) букв. Пересоздаётся, только если
/// поменялись текст, стиль, ширина или масштаб шрифта.
class _LineLayout {
  _LineLayout._(
    this.text,
    this.style,
    this.maxLines,
    this.maxWidth,
    this.scaler,
    this.full,
  ) {
    var offset = 0;
    for (final rune in text.runes) {
      final char = String.fromCharCode(rune);
      final boxes = full.getBoxesForSelection(
        TextSelection(baseOffset: offset, extentOffset: offset + char.length),
        // верх строки целиком (а не только глифа): буква рисуется отдельным `TextPainter` со своей строкой того же стиля
        boxHeightStyle: BoxHeightStyle.max,
      );
      offset += char.length;
      letters.add(_Letter(char, boxes.isEmpty ? null : boxes.first));
    }
  }

  factory _LineLayout.reuse(
    _LineLayout? old,
    String text,
    TextStyle style,
    int maxLines,
    double maxWidth,
    TextScaler scaler,
  ) {
    if (old != null &&
        old.text == text &&
        old.style == style &&
        old.maxLines == maxLines &&
        old.maxWidth == maxWidth &&
        old.scaler == scaler) {
      return old;
    }
    old?.dispose();
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: maxLines,
      ellipsis: maxLines > 1 ? '…' : null,
    )..layout(maxWidth: maxWidth);
    return _LineLayout._(text, style, maxLines, maxWidth, scaler, painter);
  }

  final String text;
  final TextStyle style;
  final int maxLines;
  final double maxWidth;
  final TextScaler scaler;
  final TextPainter full;
  final List<_Letter> letters = [];

  void dispose() {
    full.dispose();
    for (final l in letters) {
      l.settled?.dispose();
    }
  }

  /// Готовая (непрозрачная, без размытия) буква: кэшируется.
  TextPainter settled(_Letter letter) => letter.settled ??= TextPainter(
    text: TextSpan(text: letter.char, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();
}

class _Letter {
  _Letter(this.char, this.box);

  final String char;
  final TextBox? box;
  TextPainter? settled;
}

/// `Paint` буквы на доле появления [p] (0…1): белый с прозрачностью [p] и мягкое размытие маски [greetingLetterBlur] × (1 − p) (при
/// размытии меньше 0,4 pt его нет). Фильтров изображения нет.
@visibleForTesting
Paint greetingLetterPaint(double p) {
  final blur = greetingLetterBlur * (1 - p);
  return Paint()
    ..color = BrandColors.white.withValues(alpha: p)
    ..maskFilter = blur > 0.4 ? MaskFilter.blur(BlurStyle.normal, blur) : null;
}

class _LettersPainter extends CustomPainter {
  _LettersPainter(this.layout, this.line, this.elapsed);

  final _LineLayout layout;
  final int line;
  final Duration elapsed;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < layout.letters.length; i++) {
      final letter = layout.letters[i];
      final box = letter.box;
      if (box == null || letter.char.trim().isEmpty) continue;
      final p = greetingLetterAt(line, i, elapsed);
      if (p <= 0) continue;
      final at = Offset(box.left, box.top + greetingLetterRise * (1 - p));
      if (p >= 1) {
        layout.settled(letter).paint(canvas, at);
        continue;
      }
      final paint = greetingLetterPaint(p);
      final painter = TextPainter(
        text: TextSpan(
          text: letter.char,
          style: layout.style.copyWith(color: null, foreground: paint),
        ),
        textDirection: TextDirection.ltr,
        textScaler: layout.scaler,
      )..layout();
      painter.paint(canvas, at);
      painter.dispose();
    }
  }

  @override
  bool shouldRepaint(_LettersPainter old) =>
      old.elapsed != elapsed || old.layout != layout || old.line != line;
}
