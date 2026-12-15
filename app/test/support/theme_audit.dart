// ignore_for_file: deprecated_member_use
// (семантику в тестах отдаёт только `binding.pipelineOwner`: у корневого владельца `semanticsOwner` пуст)
import 'package:app/app/theme.dart';
import 'package:app/features/charts/ui/chart_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'wcag.dart';

// Аудит темы на настоящем экране: что нарисовано и какой у него цвет. Работает по дереву виджетов (текст, значки, заливки и рамки),
// холст графиков сюда не попадает (его цвета держат тесты рисовальщиков). Спецификация допустимых цветов записана здесь отдельно
// от кода темы: у каждой темы свой набор, а чужой цвет (например, белая карточка в тёмной теме) считается ошибкой.

/// Переключает тему системы телефона (`platformBrightnessTestValue`) и ждёт, пока тема доиграет.
Future<void> setSystemBrightness(WidgetTester tester, Brightness b) async {
  tester.platformDispatcher.platformBrightnessTestValue = b;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  await tester.pumpAndSettle();
}

/// Заливки и рамки, допустимые у темы с палитрой [p] (и графики [c]).
Set<int> allowedSurfaces(AppPalette p, ChartPalette c) => {
  for (final x in [
    p.background,
    p.card,
    p.cardBorder,
    p.fieldBorder,
    p.note,
    p.accent,
    p.accentFill,
    p.accentPressed,
    p.accentTint,
    p.error,
    p.disabledButton,
    p.alertBackground,
    p.alertBorder,
    p.calmBackground,
    p.calmBorder,
    p.warnBackground,
    // точки вида суммы в календаре и тёмная заливка выбранной даты: цвета текста палитры в роли заливки
    p.text,
    p.textSecondary,
    p.calmText,
    p.warnText,
    c.line,
    c.income,
    c.expense,
    c.outline,
    c.grid,
    c.selection,
    c.marker,
    c.otherCategory,
    c.payment,
    ...c.categories,
    ...c.aging.values,
  ])
    x.toARGB32(),
};

/// Цвета текста и значков, допустимые у темы с палитрой [p].
Set<int> allowedForeground(AppPalette p) => {
  for (final x in [
    p.text,
    p.textSecondary,
    p.hint,
    p.accent,
    p.onAccent,
    p.onAccentTint,
    p.error,
    p.onError,
    p.alertText,
    p.calmText,
    p.warnText,
    p.noteText,
    // число выбранной даты в календаре: цвет экрана на тёмной заливке
    p.background,
  ])
    x.toARGB32(),
};

class TextSample {
  const TextSample(this.text, this.color, this.background, this.contrast);

  final String text;
  final Color color;
  final Color background;
  final double contrast;

  @override
  String toString() =>
      '«$text»: ${contrast.toStringAsFixed(2)}:1 '
      '(текст ${color.toARGB32().toRadixString(16)} на ${background.toARGB32().toRadixString(16)})';
}

/// Лежит ли [element] внутри карточки компании наверху «Обзора»: она всегда фирменная (градиент входа, белый текст, мятный и
/// коралловый для изменений, янтарная и коралловая полоски) и от темы не зависит, поэтому цвета из палитры темы к ней не
/// применяются; её пары текст/фон держит `hero_card_contrast_test`, а здесь текст на градиенте проверяется по самому светлому месту.
bool inHeroCard(Element element) => _insideKey(element, 'hero-card');

/// Лежит ли [element] внутри плашки выбора магазинов: она тоже фирменная (градиент, свечения, белый текст, мятная «Готово»), от темы не
/// зависит; её пары текст/фон держит `store_plate_contrast_test` (по самому светлому месту градиента и свечениям), а здесь она пропускается.
bool inStorePlate(Element element) => _insideKey(element, 'store-plate');

bool _insideKey(Element element, String key) {
  var found = false;
  element.visitAncestorElements((a) {
    if (a.widget.key == Key(key)) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

/// Самый светлый цвет градиента (худшее место для светлого текста) или `null`, если у заливки градиента нет.
Color? lightestGradientStop(Decoration d) {
  if (d is! BoxDecoration) return null;
  final g = d.gradient;
  if (g == null || g.colors.isEmpty) return null;
  return g.colors.reduce(
    (a, b) => a.computeLuminance() >= b.computeLuminance() ? a : b,
  );
}

/// Заливка, на которой лежит [element]: ближайшие предки с цветом до первой непрозрачной заливки, прозрачные накладываются.
Color backgroundBehind(Element element, Color fallback) {
  final layers = <Color>[];
  element.visitAncestorElements((a) {
    final w = a.widget;
    Color? c;
    if (w is DecoratedBox && w.position == DecorationPosition.background) {
      final d = w.decoration;
      if (d is BoxDecoration) c = d.color ?? lightestGradientStop(d);
    } else if (w is ColoredBox) {
      c = w.color;
    } else if (w is Material && w.type != MaterialType.transparency) {
      c = w.color;
    }
    if (c != null && c.a > 0) {
      layers.add(c);
      if (c.a >= 1) return false;
    }
    return true;
  });
  var result = fallback;
  for (final c in layers.reversed) {
    result = Color.alphaBlend(c, result);
  }
  return result;
}

/// Каждый видимый кусок текста (и значок, он тоже `RichText`) с цветом и заливкой под ним.
List<TextSample> textSamples(WidgetTester tester, Color fallbackBackground) {
  final out = <TextSample>[];
  for (final e in find.byType(RichText).evaluate()) {
    if (inStorePlate(e)) continue;
    final rich = e.widget as RichText;
    final root = rich.text;
    void visit(InlineSpan span, TextStyle? inherited) {
      final style = span.style == null
          ? inherited
          : (inherited?.merge(span.style) ?? span.style);
      if (span is TextSpan) {
        final text = span.text;
        final color = style?.color;
        if (text != null && text.trim().isNotEmpty && color != null) {
          if (color.a > 0) {
            final bg = backgroundBehind(e, fallbackBackground);
            final shown = Color.alphaBlend(color, bg);
            out.add(TextSample(text, color, bg, wcagContrast(shown, bg)));
          }
        }
        for (final child in span.children ?? const <InlineSpan>[]) {
          visit(child, style);
        }
      }
    }

    visit(root, null);
  }
  return out;
}

/// Все заливки и рамки виджетов дерева (только непрозрачные).
Set<int> paintedSurfaces(WidgetTester tester) {
  final colors = <int>{};
  void add(Color? c) {
    if (c != null && c.a >= 1) colors.add(c.toARGB32());
  }

  void addBorder(BoxBorder? b) {
    if (b is Border) {
      for (final s in [b.top, b.right, b.bottom, b.left]) {
        if (s.style != BorderStyle.none) add(s.color);
      }
    }
  }

  for (final e
      in find
          .byWidgetPredicate(
            (w) => w is DecoratedBox || w is ColoredBox || w is Material,
          )
          .evaluate()) {
    final w = e.widget;
    if (inHeroCard(e) || inStorePlate(e)) continue;
    if (w is DecoratedBox) {
      final d = w.decoration;
      if (d is BoxDecoration) {
        add(d.color);
        addBorder(d.border);
      }
    } else if (w is ColoredBox) {
      add(w.color);
    } else if (w is Material && w.type != MaterialType.transparency) {
      add(w.color);
    }
  }
  return colors;
}

/// Цвета текста и значков (непрозрачные).
Set<int> paintedForeground(WidgetTester tester) {
  final colors = <int>{};
  for (final e in find.byType(RichText).evaluate()) {
    if (inHeroCard(e) || inStorePlate(e)) continue;
    void visit(InlineSpan span, TextStyle? inherited) {
      final style = span.style == null
          ? inherited
          : (inherited?.merge(span.style) ?? span.style);
      if (span is TextSpan) {
        final t = span.text;
        final c = style?.color;
        if (t != null && t.trim().isNotEmpty && c != null && c.a >= 1) {
          colors.add(c.toARGB32());
        }
        for (final child in span.children ?? const <InlineSpan>[]) {
          visit(child, style);
        }
      }
    }

    visit((e.widget as RichText).text, null);
  }
  return colors;
}

String _hex(int argb) => '#${argb.toRadixString(16).padLeft(8, '0')}';

/// Проверяет экран в теме [brightness]: тема действительно такая, фон экрана из палитры, весь видимый текст не ниже 4,5:1 на своей
/// заливке, а заливки, рамки и цвета текста — только из палитры этой темы (чужой цвет значит, что где-то цвет задан в обход
/// темы).
void auditTheme(WidgetTester tester, Brightness brightness, {String? where}) {
  final tag = '${where ?? 'экран'}, ${brightness.name}';
  final scaffold = find.byType(Scaffold).evaluate().first;
  final theme = Theme.of(scaffold);
  final p = AppPalette.of(brightness);
  expect(theme.brightness, brightness, reason: '$tag: тема');
  expect(
    theme.scaffoldBackgroundColor,
    p.background,
    reason: '$tag: фон экрана',
  );

  final low = [
    for (final s in textSamples(tester, p.background))
      if (s.contrast < 4.5) s,
  ];
  expect(low, isEmpty, reason: '$tag: текст ниже 4,5:1: $low');

  final c = ChartPalette.of(brightness);
  final foreign = paintedSurfaces(tester)
      .difference(allowedSurfaces(p, c))
      .map(_hex)
      .toList();
  expect(
    foreign,
    isEmpty,
    reason: '$tag: заливки и рамки не из палитры: $foreign',
  );

  final foreignText = paintedForeground(tester)
      .difference(allowedForeground(p))
      .map(_hex)
      .toList();
  expect(
    foreignText,
    isEmpty,
    reason: '$tag: цвета текста и значков не из палитры: $foreignText',
  );
}

/// Раскладка: каждый видимый текст с его прямоугольником. Не зависит от цвета, поэтому в обеих темах она одинакова.
List<String> layoutSnapshot(WidgetTester tester) => [
  for (final e in find.byType(RichText).evaluate())
    '${(e.widget as RichText).text.toPlainText()} @ '
        '${(e.renderObject! as RenderBox).localToGlobal(Offset.zero)} '
        '${(e.renderObject! as RenderBox).size}',
];

/// Дерево семантики без номеров и хэшей: подписи, роли, действия и области одинаковы в обеих темах.
String semanticsSnapshot(WidgetTester tester) => tester
    .binding
    .pipelineOwner
    .semanticsOwner!
    .rootSemanticsNode!
    .toStringDeep()
    .replaceAll(RegExp(r'#[0-9a-f]+'), '#');
