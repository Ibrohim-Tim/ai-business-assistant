// Контраст подписей вкладок нижней панели. Пиксельная проверка Flutter (`textContrastGuideline`) берёт самый частый
// тёмный цвет в прямоугольнике текста; у тонкого короткого слова «Ещё» (12 pt, обычное начертание) на устройстве чаще
// всего встречается сглаженный пиксель (25% цвета текста), и проверка выдаёт 1,43:1 при настоящем контрасте 6,17:1.
// Поэтому подписи вкладок проверяются точным расчётом по цветам, а пикселями — всё остальное.
//
// Исключение узкое: пиксельная проверка пропускает только узлы с идентификатором `navTabSemanticsId`, который ставит сама
// панель. Расчёт при этом требует, чтобы таких узлов в дереве было ровно столько, сколько вкладок у панели, у каждой
// вкладки нашлась своя подпись и цвет, а коэффициент был не меньше порога: лишний узел с этим идентификатором или
// вкладка без проверки роняют расчёт, а не проходят молча.
import 'package:app/app/shell.dart' show AppNavBar, navTabSemanticsId;
import 'package:app/features/charts/ui/chart_widgets.dart'
    show chartSemanticsId;
import 'package:app/features/chat/ui/chat_screen.dart'
    show chatGroupSemanticsId;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/wcag.dart';

/// Порог для подписи вкладки: 12 pt обычного или полужирного начертания, то есть мелкий текст (WCAG: 4,5:1).
const double navLabelMinContrast = 4.5;

/// Пиксельная проверка контраста текста, которая пропускает только узлы, контраст которых считается отдельно по цветам:
/// подписи вкладок панели (`navTabSemanticsId`, расчёт здесь), карточки графиков (`chartSemanticsId`: в прямоугольнике узла
/// картинка графика, а не подпись; расчёт в `chart_checks.dart`, там же проверка, что таких узлов столько, сколько карточек) и
/// заголовки групп чипов пустого чата (`chatGroupSemanticsId`, расчёт и геометрия в `chat_group_contrast.dart`: окно Flutter там
/// вся строка заголовка, из-за этого на устройстве проверка принимает сглаженный пиксель за цвет текста).
class PixelContrastExceptNavTabs extends MinimumTextContrastGuideline {
  const PixelContrastExceptNavTabs();

  @override
  bool shouldSkipNode(SemanticsData data) =>
      super.shouldSkipNode(data) ||
      data.identifier == navTabSemanticsId ||
      data.identifier == chartSemanticsId ||
      data.identifier == chatGroupSemanticsId;
}

/// Проверка контраста текста для слоя 5: всё пикселями, кроме подписей вкладок и карточек графиков.
const AccessibilityGuideline textContrastExceptNavTabs =
    PixelContrastExceptNavTabs();

/// Результат расчёта по вкладкам панели на текущем экране.
class NavLabelContrast {
  const NavLabelContrast({
    required this.tabs,
    required this.ratios,
    required this.problems,
  });

  /// Сколько узлов вкладок найдено в дереве семантики.
  final int tabs;

  /// Коэффициент по каждой вкладке в порядке панели: подпись → коэффициент.
  final Map<String, double> ratios;
  final List<String> problems;

  double get minRatio =>
      ratios.isEmpty ? 0 : ratios.values.reduce((a, b) => a < b ? a : b);

  bool get ok => problems.isEmpty;

  /// Строка итога для журнала слоя 5.
  String get summary =>
      'подписи вкладок: $tabs, контраст ${minRatio.toStringAsFixed(2)}:1 расчётом';
}

/// Обход дерева семантики сверху вниз (узел, затем потомки).
Iterable<SemanticsNode> walkSemantics(SemanticsNode node) sync* {
  yield node;
  final children = <SemanticsNode>[];
  node.visitChildren((child) {
    children.add(child);
    return true;
  });
  for (final child in children) {
    yield* walkSemantics(child);
  }
}

/// Считает контраст подписи каждой вкладки панели с фоном панели по цветам, без отрисовки. Нужна включённая семантика
/// (`tester.ensureSemantics()`). Проблемы: панели нет, число узлов вкладок не равно числу вкладок, подпись без узла или
/// без явного цвета, контраст ниже [minimum].
NavLabelContrast checkNavLabelContrast(
  WidgetTester tester, {
  double minimum = navLabelMinContrast,
}) {
  final problems = <String>[];
  final ratios = <String, double>{};
  final barFinder = find.byType(AppNavBar);
  if (barFinder.evaluate().length != 1) {
    return NavLabelContrast(
      tabs: 0,
      ratios: ratios,
      problems: ['нижней панели нет или их больше одной'],
    );
  }
  final bar = tester.widget<AppNavBar>(barFinder);
  final owner = tester.binding.renderViews.first.owner!.semanticsOwner;
  final root = owner?.rootSemanticsNode;
  if (root == null) {
    return NavLabelContrast(
      tabs: 0,
      ratios: ratios,
      problems: ['семантика выключена: нужен tester.ensureSemantics()'],
    );
  }
  final tabNodes = [
    for (final node in walkSemantics(root))
      if (node.getSemanticsData().identifier == navTabSemanticsId) node,
  ];
  final expected = bar.destinations.length;
  if (tabNodes.length != expected) {
    problems.add(
      'узлов вкладок ${tabNodes.length}, а вкладок на панели $expected',
    );
  }
  final labelsInTree = {for (final n in tabNodes) n.getSemanticsData().label};
  for (final d in bar.destinations) {
    // в семантике вкладка может называться иначе, чем видимая подпись («ИИ» читается «Спросить ИИ»)
    if (!labelsInTree.contains(d.semanticsLabel ?? d.label)) {
      problems.add('у вкладки «${d.label}» нет узла семантики');
    }
  }

  // фон панели: заливка первого Container панели (на ней стоят все подписи)
  final container = tester.widget<Container>(
    find.descendant(of: barFinder, matching: find.byType(Container)).first,
  );
  final background = (container.decoration as BoxDecoration?)?.color;
  if (background == null || background.a != 1) {
    problems.add('фон панели не задан непрозрачным цветом');
    return NavLabelContrast(
      tabs: tabNodes.length,
      ratios: ratios,
      problems: problems,
    );
  }

  for (final d in bar.destinations) {
    final text = find.descendant(of: barFinder, matching: find.text(d.label));
    if (text.evaluate().length != 1) {
      problems.add(
        'подпись «${d.label}»: текстов на панели ${text.evaluate().length}, нужен один',
      );
      continue;
    }
    final color = tester.widget<Text>(text).style?.color;
    if (color == null) {
      problems.add('подпись «${d.label}»: цвет не задан явно');
      continue;
    }
    final ratio = wcagContrast(Color.alphaBlend(color, background), background);
    ratios[d.label] = ratio;
    if (ratio < minimum) {
      problems.add(
        'подпись «${d.label}»: контраст ${ratio.toStringAsFixed(2)}:1, нужно не меньше ${minimum.toStringAsFixed(1)}:1',
      );
    }
  }
  return NavLabelContrast(
    tabs: tabNodes.length,
    ratios: ratios,
    problems: problems,
  );
}
