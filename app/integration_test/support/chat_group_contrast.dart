// Контраст заголовков групп чипов пустого чата «ИИ» («Деньги», «Долги», «Расходы и прибыль», «Сроки»).
// Пиксельная проверка Flutter (`textContrastGuideline`) берёт окно вокруг текста: прямоугольник виджета Text плюс 4 pt. Заголовок
// лежит в строке во всю ширину ленты, поэтому окно 376 × 27 pt, а сам текст занимает около 1% его площади (остальное фон). Проверка
// делит цвета окна по средней светлоте и берёт самый частый в каждой половине; фон всегда в светлой половине (в тёмной теме в
// тёмной), а во второй оказываются все остальные пиксели, и самым частым из них может быть сглаженный пиксель (11% цвета текста
// поверх фона), а не пиксель самого текста. Снимок сверху к тому же уменьшен до 1 pt на пиксель. Слой 5 показал это на устройстве:
// «Сроки» 1.16 (светлая тема, #f6f5f0 и #e5e5e2) и 1.22 (тёмная, #091418 и #1c272b); оба «тёмных» цвета не принадлежат палитрам и
// лежат на отрезке между фоном и цветом текста с одним и тем же коэффициентом 0.109, то есть соседних цветов в окне нет, а проверка
// приняла сглаженный пиксель за текст (доказано в `test/features/chat/ui/chat_edge_test.dart`; в виджет-тесте с Roboto у «Сроки» меньше
// всего полностью закрашенных пикселей из всех заголовков). Тот же приём, что у подписей вкладок (`nav_contrast.dart`: «Ещё» 1.43 при 6.17).
//
// Поэтому эти заголовки проверяются точным расчётом по цветам и геометрией, а пикселями — всё остальное. Исключение узкое: пиксельная
// проверка пропускает только узлы с идентификатором `chatGroupSemanticsId`, который ставит сам экран; расчёт при этом требует, чтобы
// у каждого видимого узла с этим идентификатором был свой построенный заголовок, у заголовка, лежащего в ленте целиком, ровно один
// видимый узел, цвет текста был задан явно, а коэффициент к фону экрана был не меньше порога; такой заголовок обязан быть не
// перекрыт другим виджетом. Лента ленивая: заголовки в запасе кэша за краем построены, у них есть скрытые узлы (VoiceOver их не читает),
// а искатель по умолчанию такие элементы не видит (`skipOffstage`), поэтому сравниваются только видимые узлы, а построенные
// заголовки ищутся с `skipOffstage: false` (слой 5 на 2.0: «узлов 2, построено 1», второй был скрытым узлом заголовка в запасе кэша).
// Лишний видимый узел, заголовок в ленте без узла или без цвета роняют расчёт.
import 'package:app/features/chat/domain/chat_chips.dart' show chatChipGroups;
import 'package:app/features/chat/ui/chat_screen.dart'
    show chatGroupSemanticsId;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/wcag.dart';
import 'nav_contrast.dart' show walkSemantics;

/// Порог для заголовка группы: 13 pt обычного начертания, то есть мелкий текст (WCAG: 4,5:1).
const double chatGroupMinContrast = 4.5;

/// Результат расчёта по заголовкам групп чипов на текущем экране чата.
class ChatGroupContrast {
  const ChatGroupContrast({
    required this.titles,
    required this.ratios,
    required this.problems,
  });

  /// Сколько заголовков групп построено в ленте (лента ленивая: на крупном шрифте их может быть меньше четырёх).
  final int titles;

  /// Название группы → коэффициент контраста к фону экрана.
  final Map<String, double> ratios;
  final List<String> problems;

  double get minRatio =>
      ratios.isEmpty ? 0 : ratios.values.reduce((a, b) => a < b ? a : b);

  bool get ok => problems.isEmpty;

  /// Строка итога для журнала слоя 5.
  String get summary => ratios.isEmpty
      ? 'заголовки групп чата: $titles'
      : 'заголовки групп чата: $titles, контраст ${minRatio.toStringAsFixed(2)}:1 расчётом';
}

bool _isGroupTitle(Widget w) =>
    w is Text &&
    w.key is ValueKey<String> &&
    (w.key! as ValueKey<String>).value.startsWith('chat-group-');

/// Считает контраст заголовков групп с фоном экрана по цветам, без отрисовки, и проверяет геометрию видимых заголовков. Нужна
/// включённая семантика (`tester.ensureSemantics()`). [atLeast] — сколько заголовков должно быть построено (на крупном шрифте лента
/// ленивая, поэтому задаёт вызывающий). Проблемы: число узлов не равно числу заголовков, заголовок без узла, без явного цвета или
/// с неизвестным названием, фон экрана не задан непрозрачным цветом, контраст ниже [minimum], видимый заголовок скрыт или перекрыт.
ChatGroupContrast checkChatGroupContrast(
  WidgetTester tester, {
  int atLeast = 0,
  double minimum = chatGroupMinContrast,
}) {
  final problems = <String>[];
  final ratios = <String, double>{};
  final owner = tester.binding.renderViews.first.owner!.semanticsOwner;
  final root = owner?.rootSemanticsNode;
  if (root == null) {
    return ChatGroupContrast(
      titles: 0,
      ratios: ratios,
      problems: ['семантика выключена: нужен tester.ensureSemantics()'],
    );
  }
  final screen = find.byKey(const Key('chat-screen'));
  if (screen.evaluate().length != 1) {
    return ChatGroupContrast(
      titles: 0,
      ratios: ratios,
      problems: ['экрана чата нет или их больше одного'],
    );
  }
  // Узлы с идентификатором: не скрытые (скрытый узел VoiceOver не читает, а лента ленивая: заголовки за краем, но внутри запаса
  // кэша, построены и имеют скрытые узлы). Сравниваются именно видимые узлы с построенными заголовками.
  final allNodes = [
    for (final node in walkSemantics(root))
      if (node.getSemanticsData().identifier == chatGroupSemanticsId) node,
  ];
  final nodes = [
    for (final node in allNodes)
      if (!node.flagsCollection.isHidden && !node.isInvisible) node,
  ];
  // skipOffstage: false: лента строит заголовки и в запасе кэша за краем, искатель по умолчанию такие «закулисные» элементы не
  // видит, а их узлы семантики в дереве есть (скрытые)
  final titleFinder = find.byWidgetPredicate(
    _isGroupTitle,
    skipOffstage: false,
  );
  final built = titleFinder.evaluate().length;
  final builtLabels = {
    for (final e in titleFinder.evaluate()) (e.widget as Text).data ?? '',
  };
  for (final n in nodes) {
    final label = n.getSemanticsData().label;
    if (!builtLabels.contains(label)) {
      problems.add(
        'видимый узел с идентификатором «$label» не соответствует ни одному построенному заголовку (построено: ${builtLabels.length}, узлов с идентификатором: ${allNodes.length}, видимых: ${nodes.length})',
      );
    }
  }
  if (nodes.map((n) => n.getSemanticsData().label).toSet().length !=
      nodes.length) {
    problems.add('два видимых узла с одним названием заголовка');
  }
  if (built < atLeast) {
    problems.add('построено заголовков $built, нужно не меньше $atLeast');
  }

  // фон экрана: заливка Scaffold, в котором стоит лента
  final scaffold = find.ancestor(of: screen, matching: find.byType(Scaffold));
  final background = scaffold.evaluate().isEmpty
      ? null
      : tester.widget<Scaffold>(scaffold.first).backgroundColor;
  if (background == null || background.a != 1) {
    problems.add('фон экрана не задан непрозрачным цветом');
    return ChatGroupContrast(titles: built, ratios: ratios, problems: problems);
  }

  final viewport = tester.getRect(
    find.descendant(of: screen, matching: find.byType(Scrollable)).first,
  );
  final known = {for (final g in chatChipGroups) g.title};
  for (final element in titleFinder.evaluate()) {
    final text = element.widget as Text;
    final title = text.data ?? '';
    if (!known.contains(title)) {
      problems.add('заголовок «$title» не из списка групп чипов');
      continue;
    }
    final color = text.style?.color;
    if (color == null) {
      problems.add('заголовок «$title»: цвет не задан явно');
      continue;
    }
    final ratio = wcagContrast(Color.alphaBlend(color, background), background);
    ratios[title] = ratio;
    if (ratio < minimum) {
      problems.add(
        'заголовок «$title»: контраст ${ratio.toStringAsFixed(2)}:1, нужно не меньше ${minimum.toStringAsFixed(1)}:1',
      );
    }
    // геометрия: заголовок, лежащий в ленте целиком, читается (есть ровно один видимый узел с его названием) и виден (поверх него
    // ничего нет); у лежащего за краем или обрезанного краем узла может не быть, это не ошибка
    final rect = tester.getRect(find.byWidget(text, skipOffstage: false));
    final inside =
        rect.top >= viewport.top - 0.5 && rect.bottom <= viewport.bottom + 0.5;
    if (inside) {
      final visible = nodes
          .where((n) => n.getSemanticsData().label == title)
          .length;
      if (visible != 1) {
        problems.add(
          'у заголовка «$title», лежащего в ленте, видимых узлов с идентификатором $visible, нужен один (всего узлов с идентификатором ${allNodes.length})',
        );
      }
      if (find.byWidget(text).hitTestable().evaluate().length != 1) {
        problems.add('заголовок «$title» перекрыт другим виджетом');
      }
    }
  }
  return ChatGroupContrast(titles: built, ratios: ratios, problems: problems);
}
