import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import 'layout_checks.dart' show headerClampedKeys;

/// Слово (кусок до пробела или дефиса) и его ширина против ширины, доступной абзацу.
class WordFit {
  WordFit(this.text, this.word, this.width, this.available);

  final String text;
  final String word;
  final double width;
  final double available;

  bool get fits => width <= available + 0.5;

  @override
  String toString() =>
      '«$word» ${width.toStringAsFixed(1)} из ${available.toStringAsFixed(1)} pt (в «${text.length > 40 ? '${text.substring(0, 40)}…' : text}»)';
}

/// Абзацы с экрана, которые проверяются: все `Text`, кроме названия клиента и сферы (там две строки с многоточием намеренно)
/// и сумм под `FittedBox` (они не переносятся, а уменьшаются).
Iterable<RenderParagraph> _paragraphs(WidgetTester tester) sync* {
  for (final element in find.byType(Text).evaluate()) {
    final widget = element.widget as Text;
    if (headerClampedKeys.contains(widget.key)) continue;
    if (find
        .ancestor(of: find.byWidget(widget), matching: find.byType(FittedBox))
        .evaluate()
        .isNotEmpty) {
      continue;
    }
    final paragraph = find
        .descendant(of: find.byWidget(widget), matching: find.byType(RichText))
        .evaluate()
        .firstOrNull
        ?.renderObject;
    if (paragraph is RenderParagraph && paragraph.hasSize) yield paragraph;
  }
}

/// Куски слов: по пробелам и после дефиса (там перенос законен). Неразрывный пробел слово не делит.
Iterable<String> _words(String text) => text
    .split(RegExp(r'[ \n\t]+'))
    .expand(
      (w) => w
          .splitMapJoin(
            RegExp(r'[-–—]'),
            onMatch: (m) => '${m[0]}\u0000',
            onNonMatch: (s) => s,
          )
          .split('\u0000'),
    )
    .where((w) => w.isNotEmpty);

/// Ширина каждого слова в стиле и масштабе самого абзаца и ширина, доступная абзацу.
List<WordFit> wordFits(WidgetTester tester) {
  final result = <WordFit>[];
  for (final paragraph in _paragraphs(tester)) {
    final span = paragraph.text;
    final text = span.toPlainText(includePlaceholders: false);
    final style = span is TextSpan ? span.style : null;
    final available = paragraph.constraints.maxWidth;
    for (final word in _words(text)) {
      final painter = TextPainter(
        text: TextSpan(text: word, style: style),
        textDirection: TextDirection.ltr,
        textScaler: paragraph.textScaler,
      )..layout();
      result.add(WordFit(text, word, painter.width, available));
      painter.dispose();
    }
  }
  return result;
}

/// Слова, которые не влезают в доступную ширину (сам абзац их тогда рвёт посреди слова).
List<WordFit> wordsThatDoNotFit(WidgetTester tester) => [
  for (final f in wordFits(tester))
    if (!f.fits) f,
];

/// Слова, разорванные посреди слова (по одному разу): абзац раскладывается тем же движком в той же ширине, стиле и масштабе, и на каждом конце
/// строки проверяется, что разрыв стоит на пробеле или дефисе, а не между двумя знаками одного слова.
Set<String> brokenWords(WidgetTester tester) {
  final broken = <String>{};
  for (final paragraph in _paragraphs(tester)) {
    final text = paragraph.text.toPlainText(includePlaceholders: false);
    final painter = TextPainter(
      text: paragraph.text,
      textDirection: paragraph.textDirection,
      textAlign: paragraph.textAlign,
      textScaler: paragraph.textScaler,
      maxLines: paragraph.maxLines,
      locale: paragraph.locale,
      strutStyle: paragraph.strutStyle,
      textWidthBasis: paragraph.textWidthBasis,
      textHeightBehavior: paragraph.textHeightBehavior,
    )..layout(maxWidth: paragraph.constraints.maxWidth);
    var offset = 0;
    while (offset < text.length) {
      final range = painter.getLineBoundary(TextPosition(offset: offset));
      if (range.end <= offset) break;
      final at = range.end;
      if (at < text.length) {
        final before = text[at - 1], after = text[at];
        const soft = {' ', '\n', '\t', '-', '–', '—'};
        if (!soft.contains(before) && !soft.contains(after)) {
          final start = text.lastIndexOf(RegExp(r'[ \n\t]'), at - 1) + 1;
          var end = text.indexOf(RegExp(r'[ \n\t]'), at);
          if (end < 0) end = text.length;
          broken.add(text.substring(start, end));
        }
      }
      offset = at;
    }
    painter.dispose();
  }
  return broken;
}

/// Раскладка выделяемого текста (`SelectableText`): у него нет `RenderParagraph`, поэтому [wordsThatDoNotFit] и
/// [brokenWords] его не видят. Здесь тот же независимый способ: слова, которые шире колонки, и слова, разорванные посреди
/// слова, считаются отдельной раскладкой `TextPainter` в стиле, масштабе и ширине самого поля, а совпадение высоты этой
/// раскладки с настоящей показывает, что обе раскладки одинаковы.
class SelectableFit {
  SelectableFit({
    required this.tooWide,
    required this.broken,
    required this.painterHeight,
    required this.actualHeight,
    required this.rect,
    required this.maxLines,
    required this.available,
  });

  /// Слова шире колонки: их разрыв посреди слова допустим.
  final Set<String> tooWide;

  /// Слова, разорванные посреди слова.
  final Set<String> broken;
  final double painterHeight;
  final double actualHeight;

  /// Прямоугольник поля на экране.
  final Rect rect;
  final int? maxLines;
  final double available;
}

SelectableFit selectableFit(WidgetTester tester, Finder selectable) {
  final editableFinder = find.descendant(
    of: selectable,
    matching: find.byType(EditableText),
  );
  final widget = tester.widget<EditableText>(editableFinder);
  final editable = tester
      .state<EditableTextState>(editableFinder)
      .renderEditable;
  final span = editable.text!;
  final text = span.toPlainText(includePlaceholders: false);
  final style = span is TextSpan ? span.style : null;
  // Ширина, в которой RenderEditable раскладывает текст: ширина поля без запаса под курсор (его ширина и зазор 1).
  final available = editable.size.width - editable.cursorWidth - 1;
  final tooWide = <String>{};
  for (final raw in text.split(RegExp(r'[ \n\t]+'))) {
    if (raw.isEmpty) continue;
    final word = TextPainter(
      text: TextSpan(text: raw, style: style),
      textDirection: TextDirection.ltr,
      textScaler: editable.textScaler,
    )..layout();
    if (word.width > available + 0.5) tooWide.add(raw);
    word.dispose();
  }
  final painter = TextPainter(
    text: span,
    textDirection: editable.textDirection,
    textAlign: editable.textAlign,
    textScaler: editable.textScaler,
    locale: editable.locale,
    strutStyle: editable.strutStyle,
    textWidthBasis: editable.textWidthBasis,
    textHeightBehavior: editable.textHeightBehavior,
  )..layout(maxWidth: available);
  final broken = <String>{};
  var offset = 0;
  while (offset < text.length) {
    final range = painter.getLineBoundary(TextPosition(offset: offset));
    if (range.end <= offset) break;
    final at = range.end;
    if (at < text.length) {
      final before = text[at - 1], after = text[at];
      const soft = {' ', '\n', '\t', '-', '–', '—'};
      if (!soft.contains(before) && !soft.contains(after)) {
        final start = text.lastIndexOf(RegExp(r'[ \n\t]'), at - 1) + 1;
        var end = text.indexOf(RegExp(r'[ \n\t]'), at);
        if (end < 0) end = text.length;
        broken.add(text.substring(start, end));
      }
    }
    offset = at;
  }
  final box = editable;
  final rect = MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
  final result = SelectableFit(
    tooWide: tooWide,
    broken: broken,
    painterHeight: painter.height,
    actualHeight: editable.size.height,
    rect: rect,
    maxLines: widget.maxLines,
    available: available,
  );
  painter.dispose();
  return result;
}
