import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Тексты не обрезаются многоточием и не ограничены по строкам; все они по горизонтали внутри экрана.
void expectNothingClipped(WidgetTester tester, double width) {
  for (final element in find.byType(Text).evaluate()) {
    final text = element.widget as Text;
    final what = text.data ?? text.textSpan?.toPlainText() ?? '';
    final shortWhat = what.length > 40 ? '${what.substring(0, 40)}…' : what;
    expect(text.maxLines, isNull, reason: 'maxLines у «$shortWhat»');
    expect(
      text.overflow == null || text.overflow == TextOverflow.clip,
      isTrue,
      reason: 'overflow у «$shortWhat»',
    );
    // Прямоугольник с учётом преобразований предков (FittedBox уменьшает сумму, а не обрезает её).
    final box = element.renderObject! as RenderBox;
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    expect(
      rect.left,
      greaterThanOrEqualTo(-0.5),
      reason: '«$shortWhat» левее экрана',
    );
    expect(
      rect.right,
      lessThanOrEqualTo(width + 0.5),
      reason: '«$shortWhat» правее экрана: ${rect.right} > $width',
    );
  }
}

/// Абзац с этим текстом получил всю высоту, которая ему нужна, и не обрезан по числу строк.
void expectParagraphFits(String text) {
  final paragraph =
      find
              .descendant(of: find.text(text), matching: find.byType(RichText))
              .evaluate()
              .first
              .renderObject!
          as RenderParagraph;
  final what = text.length > 40 ? '${text.substring(0, 40)}…' : text;
  expect(paragraph.didExceedMaxLines, isFalse, reason: 'обрезан «$what»');
  expect(
    paragraph.getMaxIntrinsicHeight(paragraph.size.width),
    lessThanOrEqualTo(paragraph.size.height + 0.5),
    reason: 'не хватило высоты «$what»',
  );
}

/// Рамки идут друг под другом и не налезают одна на другую (проверяются парами, обе должны быть построены).
void expectNoOverlapBetween(WidgetTester tester, List<Finder> boxes) {
  for (var i = 1; i < boxes.length; i++) {
    if (boxes[i - 1].evaluate().isEmpty || boxes[i].evaluate().isEmpty) {
      continue;
    }
    expect(
      tester.getTopLeft(boxes[i]).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(boxes[i - 1]).dy - 0.5),
      reason: 'рамка $i налезает на предыдущую',
    );
  }
}
