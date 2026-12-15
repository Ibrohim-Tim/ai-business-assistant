import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Название клиента и сфера на вкладке «Ещё»: предел в две строки задан намеренно.
final Set<Key> headerClampedKeys = {
  const Key('company-name'),
  const Key('company-industry'),
};

/// Ключ текста карточки компании («hero-…»): у неё предел строк задан намеренно.
bool _isHeroKey(Key? key) =>
    (key is ValueKey<String> && key.value.startsWith('hero-')) ||
    (key is GlobalKey && key.toString().contains('hero-'));

/// Тексты не обрезаются многоточием и не ограничены по строкам; все они по горизонтали внутри экрана.
/// [skipLimits] — тексты, у которых само приложение или Material ставит `maxLines`/многоточие (подсказка поля ввода): для
/// них ограничения не проверяются (их отсутствие обрезки проверяют отдельно по `didExceedMaxLines`), но по горизонтали они
/// всё равно должны лежать внутри экрана.
bool _isBarTitleKey(Key? key) =>
    key == const Key('detail-bar-title') ||
    key == const Key('detail-back-label') ||
    key == const Key('tab-title-bar-text');

void expectNothingClipped(
  WidgetTester tester,
  double width, {
  Set<String> skipLimits = const {},
}) {
  for (final element in find.byType(Text).evaluate()) {
    final text = element.widget as Text;
    final what = text.data ?? text.textSpan?.toPlainText() ?? '';
    final shortWhat = what.length > 40 ? '${what.substring(0, 40)}…' : what;
    if (headerClampedKeys.contains(text.key)) {
      // Название клиента и сфера на «Ещё»: не больше двух строк с многоточием (так задумано), полный текст остаётся в
      // дереве семантики; проверяется ровно этот предел, а не отсутствие предела.
      expect(text.maxLines, 2, reason: 'maxLines у «$shortWhat»');
      expect(
        text.overflow,
        TextOverflow.ellipsis,
        reason: 'overflow у «$shortWhat»',
      );
    } else if (_isBarTitleKey(text.key)) {
      // Название и подпись «назад» на закреплённой панели («назад» и вкладки): одна строка с многоточием, оно стоит по центру экрана и не должно
      // вытеснять кнопку; полный текст остаётся в большом заголовке под панелью.
      expect(text.maxLines, 1, reason: 'maxLines у «$shortWhat»');
      expect(
        text.overflow,
        TextOverflow.ellipsis,
        reason: 'overflow у «$shortWhat»',
      );
    } else if (_isHeroKey(text.key)) {
      // Карточка компании наверху «Обзора»: название в одну строку, подпись и изменение плитки не больше двух строк с многоточием
      // (так задумано, плитка не растёт без предела), значение плитки в одну строку под `FittedBox` (уменьшается, а не обрезается).
      // строка с датой предела не имеет (она одна и при нужде переносится), у остальных не больше двух строк
      expect(
        text.maxLines == null || text.maxLines! <= 2,
        isTrue,
        reason: 'maxLines у «$shortWhat»: ${text.maxLines}',
      );
    } else if (!skipLimits.contains(what)) {
      expect(text.maxLines, isNull, reason: 'maxLines у «$shortWhat»');
      expect(
        text.overflow == null || text.overflow == TextOverflow.clip,
        isTrue,
        reason: 'overflow у «$shortWhat»',
      );
    }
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

/// Подсказка пустого поля ввода показана целиком. Предел строк у неё намеренный: Material берёт его у поля (`hintMaxLines` по
/// умолчанию равен `maxLines` поля), поэтому `expectNothingClipped` пропускает ровно этот текст (`skipLimits`), а здесь проверяется то,
/// ради чего предел проверялся бы: подсказка есть, предел равен [fieldMaxLines], она не обрезана ни числом строк, ни многоточием, ей
/// хватило высоты (перенос длинного слова по буквам на самой узкой ширине при максимальном шрифте допустим: текст виден весь). Поле должно быть пустым: у непустого подсказки нет, и это тоже ошибка вызова.
void expectFieldHintIntact(
  WidgetTester tester, {
  required Finder field,
  required String hint,
  required int fieldMaxLines,
}) {
  final finder = find.descendant(of: field, matching: find.text(hint));
  expect(finder, findsOneWidget, reason: 'подсказки «$hint» нет в поле');
  final text = tester.widget<Text>(finder);
  expect(text.maxLines, fieldMaxLines, reason: 'предел строк подсказки');
  final paragraph =
      find
              .descendant(of: finder, matching: find.byType(RichText))
              .evaluate()
              .first
              .renderObject!
          as RenderParagraph;
  expect(paragraph.didExceedMaxLines, isFalse, reason: 'подсказка обрезана');
  // один прямоугольник на строку (стиль у подсказки один)
  final lines = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: hint.length),
  );
  expect(
    lines.length,
    lessThanOrEqualTo(fieldMaxLines),
    reason: 'строк подсказки ${lines.length}',
  );
  expect(
    paragraph.getMaxIntrinsicHeight(paragraph.size.width),
    lessThanOrEqualTo(paragraph.size.height + 0.5),
    reason: 'подсказке не хватило высоты',
  );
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

/// Текст (в том числе подсказка поля ввода, у которой Material ставит `maxLines: 1` и многоточие) лежит в одну строку и не
/// обрезан многоточием.
void expectOneLineNotTruncated(String text) {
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
    paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: text.length),
    ),
    hasLength(1),
    reason: '«$what» не в одну строку',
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
