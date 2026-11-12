// Проверки вкладки «Графики» для слоя 5 (и их проверка обычным `flutter test`: test/integration_support/chart_checks_test.dart).
// Холст графика и всё внутри карточки исключены из дерева семантики (карточка читается одной подписью `speech_text`), поэтому
// пиксельная проверка контраста текста их не видит, а в прямоугольнике узла карточки лежит картинка, а не подпись. Как у подписей
// вкладок (`nav_contrast.dart`), контраст считается точно по цветам: линии и столбцы не светлее 3:1 к фону карточки, подписи
// осей и тексты внутри карточек не светлее 4,5:1. Узлы карточек пиксельная проверка пропускает только по идентификатору
// `chartSemanticsId`, а здесь для каждой карточки проверяется, что узел есть, один, с подписью и без детей.

import 'package:app/app/theme.dart' show AppColors;
import 'package:app/core/state/section.dart';
import 'package:app/features/charts/bloc/chart_cubit.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/charts/ui/chart_colors.dart';
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:app/features/charts/ui/charts_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/wcag.dart';
import 'e2e_support.dart';

/// Графические элементы (линия, столбцы, контур): WCAG 1.4.11, не светлее 3:1.
const double chartGraphicMinContrast = 3.0;

/// Текст (подписи осей, тексты внутри карточек): не светлее 4,5:1.
const double chartTextMinContrast = 4.5;

/// Контраст цветов графиков с фоном карточки, расчётом. Пустой список — всё в порядке.
List<String> chartColorProblems() {
  final problems = <String>[];
  const background = AppColors.card;
  final graphics = <String, Color>{
    'линия остатка и прибыли': ChartColors.line,
    'доходы': ChartColors.income,
    'расходы': ChartColors.expense,
    'столбцы платежей': ChartColors.payment,
    'контур (неполный месяц, неизвестная сумма, рамка сегментов)':
        ChartColors.outline,
  };
  for (final e in graphics.entries) {
    final ratio = wcagContrast(e.value, background);
    if (ratio < chartGraphicMinContrast) {
      problems.add(
        '${e.key}: ${ratio.toStringAsFixed(2)}:1, нужно не меньше ${chartGraphicMinContrast.toStringAsFixed(1)}:1',
      );
    }
  }
  final axis = wcagContrast(ChartColors.axisText, background);
  if (axis < chartTextMinContrast) {
    problems.add(
      'подписи осей: ${axis.toStringAsFixed(2)}:1, нужно не меньше 4.5:1',
    );
  }
  return problems;
}

Iterable<SemanticsNode> _walk(SemanticsNode node) sync* {
  yield node;
  final children = <SemanticsNode>[];
  node.visitChildren((child) {
    children.add(child);
    return true;
  });
  for (final child in children) {
    yield* _walk(child);
  }
}

/// Сколько узлов с `chartSemanticsId` сейчас в дереве семантики (нужна включённая семантика).
int chartSemanticsNodeCount(WidgetTester tester) {
  final root =
      tester.binding.renderViews.first.owner!.semanticsOwner?.rootSemanticsNode;
  if (root == null) return 0;
  return _walk(root)
      .where((n) => n.getSemanticsData().identifier == chartSemanticsId)
      .length;
}

/// Проверка одной карточки [card] с заголовком [title] (карточка должна быть построена и находиться в видимой части списка:
/// у невидимой узла семантики нет). Нужна включённая семантика. Возвращает замечания; пусто — всё в порядке.
List<String> checkChartCard(
  WidgetTester tester,
  Finder card, {
  required String title,
}) {
  final problems = <String>[];
  if (card.evaluate().length != 1) {
    return ['карточки «$title» нет на экране или их больше одной'];
  }
  final semanticsWidgets = find.descendant(
    of: card,
    matching: find.byType(ChartSemantics),
  );
  if (semanticsWidgets.evaluate().length != 1) {
    return [
      '«$title»: подписей карточки (ChartSemantics) ${semanticsWidgets.evaluate().length}, нужна одна (нет данных или ошибка?)',
    ];
  }
  final speech = tester.widget<ChartSemantics>(semanticsWidgets).speech;
  if (speech.trim().isEmpty) {
    problems.add('«$title»: подпись для чтения вслух пуста');
  }
  final SemanticsNode node;
  try {
    node = tester.getSemantics(semanticsWidgets);
  } on Object {
    return [
      ...problems,
      '«$title»: у карточки нет узла семантики (карточка вне видимой части?)',
    ];
  }
  final data = node.getSemanticsData();
  if (data.identifier != chartSemanticsId) {
    problems.add(
      '«$title»: у узла карточки нет идентификатора $chartSemanticsId',
    );
  }
  if (data.label != speech) {
    problems.add('«$title»: подпись узла не равна speech_text карточки');
  }
  if (node.childrenCount != 0) {
    problems.add(
      '«$title»: у узла карточки ${node.childrenCount} дочерних узлов семантики, график и подписи должны быть вне дерева',
    );
  }
  // холст, полосы и список значений внутри карточки своего узла не имеют: ближайший узел — узел карточки
  for (final type in <Type>[
    LineChartView,
    BarChartView,
    SegmentedBar,
    ValueRows,
  ]) {
    final found = find.descendant(of: card, matching: find.byType(type));
    for (var i = 0; i < found.evaluate().length; i++) {
      final nearest = tester.getSemantics(found.at(i));
      if (nearest.id != node.id) {
        problems.add('«$title»: $type имеет собственный узел семантики');
      }
    }
  }
  // заголовок карточки помечен как заголовок
  final titleText = find.descendant(of: card, matching: find.text(title));
  if (titleText.evaluate().length != 1) {
    problems.add(
      '«$title»: заголовков с таким текстом ${titleText.evaluate().length}',
    );
  } else if (!isSemantics(isHeader: true)
      .matches(tester.getSemantics(titleText), <dynamic, dynamic>{})) {
    problems.add('«$title»: заголовок карточки не помечен как заголовок');
  }
  // тексты внутри карточки (в семантике их нет, пиксельная проверка их не видит): цвет к фону карточки, расчётом
  final texts = find.descendant(of: card, matching: find.byType(Text));
  for (var i = 0; i < texts.evaluate().length; i++) {
    final element = texts.evaluate().elementAt(i);
    final widget = element.widget as Text;
    final shown = widget.data ?? widget.textSpan?.toPlainText() ?? '';
    if (shown.trim().isEmpty) continue;
    final style = DefaultTextStyle.of(element).style.merge(widget.style);
    final color = style.color;
    if (color == null || color.a != 1) {
      problems.add('«$title»: у текста ${i + 1} цвет не задан непрозрачным');
      continue;
    }
    final ratio = wcagContrast(color, AppColors.card);
    if (ratio < chartTextMinContrast) {
      problems.add(
        '«$title»: текст ${i + 1}: ${ratio.toStringAsFixed(2)}:1, нужно не меньше 4.5:1',
      );
    }
  }
  return problems;
}

/// Состояния пяти Cubit вкладки «Графики»: названия карточек, которые ещё грузятся и которые с ошибкой.
({List<String> loading, List<String> failed}) chartsLoadState(
  WidgetTester tester,
) {
  final context = tester.element(find.byType(ChartsScreen));
  final loading = <String>[];
  final failed = <String>[];
  void note<T>(String name) {
    final Section<T> state = context.read<ChartCubit<T>>().state;
    if (state.data == null && state.failure != null) {
      failed.add(name);
    } else if (state.loading || state.data == null) {
      loading.add(name);
    }
  }

  note<BalanceChart>('остаток');
  note<CashflowChart>('доходы и расходы');
  note<ExpensesChart>('статьи расходов');
  note<AgingChart>('кто должен');
  note<PaymentsChart>('платежи');
  return (loading: loading, failed: failed);
}

/// Ждёт (по часам реального времени), пока все пять карточек вкладки «Графики» загрузятся. Карточка с ошибкой роняет ожидание
/// сразу, с названием карточки (без значений). Список ленивый, поэтому ждём состояние Cubit, а не появление карточки на экране.
Future<void> waitChartsLoaded(
  E2e e,
  WidgetTester tester, {
  int seconds = 30,
}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (true) {
    final state = chartsLoadState(tester);
    if (state.failed.isNotEmpty) {
      fail('карточки графиков с ошибкой: ${state.failed.join(', ')}');
    }
    if (state.loading.isEmpty) break;
    if (DateTime.now().isAfter(end)) {
      fail(
        'за $seconds с не загрузились карточки графиков: ${state.loading.join(', ')}',
      );
    }
    await e.pump(const Duration(milliseconds: 200));
  }
  await e.settle();
}

/// Сколько шагов вниз от верха списка «Графики» допускается, пока карточка не построена (список ленивый). Шаг — 80% высоты
/// окна, поэтому даже на максимальном шрифте этого с большим запасом; цикл ограничен, чтобы тест не мог зависнуть.
const int revealChartMaxSteps = 120;

/// Показывает карточку списка «Графики» при любом положении прокрутки и любом порядке вызовов. Список ленивый: карточка,
/// которую давно прокрутили, не построена, а `scrollUntilVisible` листает только вниз и падает «No element». Поэтому:
/// карточка уже построена — выравниваем её верхний край по верху окна (в обе стороны); не построена — возвращаем список наверх
/// (контроллером, не пальцем) и листаем вниз шагами, пока она не появится. Падение называет карточку (`name`) и положение
/// прокрутки (пиксели, максимум, шаги), значений с экрана в сообщении нет. Ожидание кадров задаёт вызывающий (`settle`: в
/// сквозном тесте `E2e.settle` со сторожем времени, в виджет-тесте `tester.pumpAndSettle`).
Future<void> revealChartCard(
  WidgetTester tester,
  Finder card, {
  required String name,
  Finder? scrollable,
  required Future<void> Function() settle,
}) async {
  final list = scrollable ?? find.byType(Scrollable).first;
  final settled = settle;
  ScrollPosition position() => tester.state<ScrollableState>(list).position;
  String where(int steps) {
    final p = position();
    return 'прокрутка ${p.pixels.toStringAsFixed(0)} из ${p.maxScrollExtent.toStringAsFixed(0)}, шагов вниз от верха: $steps';
  }

  var steps = 0;
  if (card.evaluate().isEmpty) {
    position().jumpTo(position().minScrollExtent);
    await settled();
    while (card.evaluate().isEmpty) {
      final p = position();
      if (steps >= revealChartMaxSteps) {
        fail(
          'карточка «$name» не построена за $revealChartMaxSteps шагов вниз (${where(steps)})',
        );
      }
      if (p.pixels >= p.maxScrollExtent) {
        fail(
          'карточка «$name» не найдена, список докручен до низа (${where(steps)})',
        );
      }
      steps++;
      p.jumpTo(
        (p.pixels + p.viewportDimension * 0.8).clamp(
          p.minScrollExtent,
          p.maxScrollExtent,
        ),
      );
      await settled();
    }
  }
  if (card.evaluate().length != 1) {
    fail(
      'карточка «$name»: на экране ${card.evaluate().length} совпадений вместо одного (${where(steps)})',
    );
  }
  await Scrollable.ensureVisible(
    tester.element(card),
    alignment: 0,
    duration: Duration.zero,
  );
  await settled();
  final windowRect = tester.getRect(list);
  final cardRect = tester.getRect(card);
  if (!cardRect.overlaps(windowRect)) {
    fail(
      'карточка «$name» после прокрутки не видна на экране (${where(steps)})',
    );
  }
}

/// Чтение карточек «Графиков» по принципу «сначала показать карточку, потом читать из неё». Список ленивый: карточка, которую
/// прокрутили, не построена, и `find`/`tester.widget` по ней падают «No element». Поэтому каждый метод показывает именно ту
/// карточку, из которой читает (`revealChartCard`), и не отдаёт наружу `Finder`, который потом пережил бы прокрутку. Сырые
/// `find.byKey(Key('chart-…'))` и `find.descendant(of: карточка …)` в слоях встречаться не должны: охрана
/// `test/integration_support/chart_reveal_guard_test.dart`.
class ChartReader {
  ChartReader(this.tester, this.settle);

  final WidgetTester tester;
  final Future<void> Function() settle;

  Finder _card(String id) => find.byKey(Key('chart-$id'));
  Finder _in(String id, Finder what) =>
      find.descendant(of: _card(id), matching: what);

  ScrollPosition get _position =>
      tester.state<ScrollableState>(find.byType(Scrollable).first).position;

  /// Показывает карточку при любом положении прокрутки.
  Future<void> show(String id) =>
      revealChartCard(tester, _card(id), name: id, settle: settle);

  /// Показывает карточку и проверяет `what` внутри неё.
  Future<void> expectIn(
    String id,
    Finder what,
    Matcher matcher, {
    required String reason,
  }) async {
    await show(id);
    expect(_in(id, what), matcher, reason: reason);
  }

  /// Показывает карточку и возвращает её виджет типа `T` (график, столбцы, список значений, полоса).
  Future<T> widget<T extends Widget>(String id) async {
    await show(id);
    return tester.widget<T>(_in(id, find.byType(T)));
  }

  /// Показывает карточку и проверяет, что в строке месяца списка значений есть каждый из текстов.
  Future<void> expectRow(
    String id,
    String monthText,
    List<String> texts, {
    required String reason,
  }) async {
    await show(id);
    final row = find
        .ancestor(
          of: _in(id, find.text(monthText)),
          matching: find.byType(Column),
        )
        .first;
    for (final text in texts) {
      expect(
        find.descendant(of: row, matching: find.text(text)),
        findsOneWidget,
        reason: reason,
      );
    }
  }

  /// Показывает карточку и возвращает её верхний край в координатах всего списка.
  Future<double> topOffset(String id) async {
    await show(id);
    return _position.pixels + tester.getTopLeft(_card(id)).dy;
  }

  /// Докручивает список до конца и возвращает нижний край карточки платежей (она последняя).
  Future<double> lastBottomAtEnd() async {
    await show('payments');
    _position.jumpTo(_position.maxScrollExtent);
    await settle();
    expect(
      _position.pixels,
      _position.maxScrollExtent,
      reason: 'прокрутка графиков не дошла до конца',
    );
    return tester.getBottomLeft(_card('payments')).dy;
  }

  /// Сколько точек ряда сейчас показано в карточке (график, столбцы или список значений).
  Future<int> points(String id) async {
    await show(id);
    if (_in(id, find.byType(LineChartView)).evaluate().isNotEmpty) {
      return (await widget<LineChartView>(id)).values.length;
    }
    if (_in(id, find.byType(BarChartView)).evaluate().isNotEmpty) {
      return (await widget<BarChartView>(id)).groups.length;
    }
    return (await widget<ValueRows>(id)).rows.length;
  }

  /// Показывает карточку и проверяет её для слоя 5 (`checkChartCard`): одна подпись, график вне семантики, цвета текстов.
  Future<List<String>> check(String id, {required String title}) async {
    await show(id);
    return checkChartCard(tester, _card(id), title: title);
  }
}
