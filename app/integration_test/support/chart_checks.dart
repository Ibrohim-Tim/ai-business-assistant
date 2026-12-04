// Проверки вкладки «Графики» для слоя 5 (и их проверка обычным `flutter test`: test/integration_support/chart_checks_test.dart).
// Холст графика и всё внутри карточки исключены из дерева семантики (карточка читается одной подписью `speech_text`), поэтому
// пиксельная проверка контраста текста их не видит, а в прямоугольнике узла карточки лежит картинка, а не подпись. Как у подписей
// вкладок (`nav_contrast.dart`), контраст считается точно по цветам: линии и столбцы не светлее 3:1 к фону карточки, подписи
// осей и тексты внутри карточек не светлее 4,5:1. Узлы карточек пиксельная проверка пропускает только по идентификатору
// `chartSemanticsId`, а здесь для каждой карточки проверяется, что узел есть, один, с подписью и без детей.

import 'package:app/app/shell.dart' show AppNavBar;
import 'package:app/app/theme.dart' show AppPalette;
import 'package:app/core/state/section.dart';
import 'package:app/features/charts/bloc/chart_cubit.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/charts/ui/chart_colors.dart';
import 'package:app/features/charts/ui/chart_details.dart' show ChartDetailPage;
import 'package:app/features/charts/ui/chart_layout.dart'
    show barChartLayout, lineChartLayout;
import 'package:app/features/charts/ui/chart_painters.dart' show BarGroup;
import 'package:app/features/charts/ui/charts_messages.dart'
    show axisNotZeroNote, backToChartsLabel, chartSelectHint;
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

/// Контраст цветов графиков с фоном карточки, расчётом, в палитре темы [brightness] (светлая и тёмная проходы слоя 5). Пустой
/// список — всё в порядке.
List<String> chartColorProblems({Brightness brightness = Brightness.light}) {
  final problems = <String>[];
  final palette = ChartPalette.of(brightness);
  final background = AppPalette.of(brightness).card;
  final graphics = <String, Color>{
    'линия остатка и прибыли': palette.line,
    'доходы': palette.income,
    'расходы': palette.expense,
    'столбцы платежей': palette.payment,
    'контур (неполный месяц, неизвестная сумма, рамка сегментов)':
        palette.outline,
  };
  for (final e in graphics.entries) {
    final ratio = wcagContrast(e.value, background);
    if (ratio < chartGraphicMinContrast) {
      problems.add(
        '${e.key}: ${ratio.toStringAsFixed(2)}:1, нужно не меньше ${chartGraphicMinContrast.toStringAsFixed(1)}:1',
      );
    }
  }
  final axis = wcagContrast(palette.axisText, background);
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
  final spokenWidget = tester.widget<ChartSemantics>(semanticsWidgets);
  final speech = spokenWidget.spoken;
  if (spokenWidget.speech.trim().isEmpty) {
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
    final ratio = wcagContrast(
      color,
      AppPalette.of(Theme.of(element).brightness).card,
    );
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
Future<void> waitChartsLoaded(E2e e, WidgetTester tester, {int seconds = 30}) =>
    waitChartsLoadedWith(tester, e.pump, e.settle, seconds: seconds);

/// То же без `E2e`: кадры ждёт вызывающий ([pump] и [settle]); так её проверяет и обычный виджет-тест.
Future<void> waitChartsLoadedWith(
  WidgetTester tester,
  Future<void> Function(Duration) pump,
  Future<void> Function() settle, {
  int seconds = 30,
}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  // экран вкладки (не его верх): он строится сразу и в дереве, как бы ни был прокручен ленивый список
  while (find.byType(ChartsScreen).evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) {
      fail('за $seconds с не появился экран «Графики»');
    }
    await pump(const Duration(milliseconds: 200));
  }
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
    await pump(const Duration(milliseconds: 200));
  }
  await settle();
}

/// Сколько раз пробуем вернуть список наверх, если положение «уезжает» обратно.
const int scrollTopAttempts = 5;

/// Возвращает первый список экрана наверх и проверяет, что он там остался. Фокус сначала снимается: после возврата с детали
/// система возвращает фокус на кнопку, с которой уходили, и при следующей перерисовке (например, при смене масштаба шрифта)
/// сама докручивает список до неё; без этого прыжок наверх на следующем кадре откатывался (верх списка не строился).
/// Падение называет положение прокрутки.
Future<void> scrollListToTop(
  WidgetTester tester,
  Future<void> Function() settle,
) async {
  ScrollPosition position() =>
      tester.state<ScrollableState>(find.byType(Scrollable).first).position;
  for (var attempt = 1; attempt <= scrollTopAttempts; attempt++) {
    FocusManager.instance.primaryFocus?.unfocus();
    position().jumpTo(position().minScrollExtent);
    await settle();
    if (position().pixels <= position().minScrollExtent + 0.5) return;
  }
  fail(
    'список не вернулся наверх за $scrollTopAttempts попыток (прокрутка ${position().pixels.toStringAsFixed(0)} из ${position().maxScrollExtent.toStringAsFixed(0)})',
  );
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

  /// Возвращает список наверх (верхняя часть вкладки — заголовок, «Данные на …», переключатель периода, первая карточка — в ленивом
  /// списке строится только наверху: после обхода деталей и возврата список остаётся прокрученным, и этих виджетов в дереве нет).
  Future<void> top() => scrollListToTop(tester, settle);

  /// Заголовок вкладки на экране (сначала список наверх).
  Future<void> expectTitle() async {
    await top();
    expect(
      find.byKey(const Key('charts-title')),
      findsOneWidget,
      reason: 'заголовок «Графики» наверху списка',
    );
  }

  /// Текст «Данные на …» (сначала список наверх); `null`, если его нет.
  Future<String?> asOfText() async {
    await top();
    final f = find.byKey(const Key('charts-as-of'));
    return f.evaluate().isEmpty ? null : tester.widget<Text>(f).data;
  }

  /// Кнопки периода «3 / 6 / 12 мес» (сначала список наверх): все три на месте, область нажатия не ниже [minHeight], выбран
  /// [selected].
  Future<void> expectPeriodButtons({
    required int selected,
    double minHeight = 44,
  }) async {
    await top();
    for (final months in const [3, 6, 12]) {
      final button = find.byKey(Key('period-$months'));
      expect(button, findsOneWidget, reason: 'кнопка периода $months мес');
      expect(
        tester.getSize(button).height >= minHeight,
        isTrue,
        reason: 'область нажатия «$months мес» ниже $minHeight',
      );
      final filled = tester.widget(button) is FilledButton;
      expect(
        filled,
        months == selected,
        reason: 'выбранный период: $months мес',
      );
    }
  }

  /// Нажимает кнопку периода (сначала список наверх) и ждёт кадров.
  Future<void> tapPeriod(int months) async {
    await top();
    await tester.tap(find.byKey(Key('period-$months')));
    await settle();
  }

  Finder _area(String id) => find.descendant(
    of: _card(id),
    matching: find.byKey(const Key('chart-area')),
  );

  /// Есть ли у карточки график с выбором точки (при масштабе больше 2,5 вместо графика список).
  Future<bool> hasChartArea(String id) async {
    await show(id);
    return _area(id).evaluate().isNotEmpty;
  }

  /// Сначала показывает карточку, затем сам график целиком (иначе нажатие попало бы под панель вкладок).
  Future<void> _showArea(String id) async {
    await show(id);
    if (_area(id).evaluate().length != 1) {
      fail('у карточки «$id» нет графика с выбором точки');
    }
    await Scrollable.ensureVisible(
      tester.element(_area(id)),
      alignment: 0.3,
      duration: Duration.zero,
    );
    await settle();
  }

  /// Нажатие на точку (группу) [index] графика карточки.
  Future<void> tapPoint(String id, int index) async {
    await _showArea(id);
    await tester.tapAt(chartPointPosition(tester, _card(id), index));
    await settle();
  }

  /// Движение пальца вдоль графика от точки [from] до точки [to]; выбранной остаётся последняя пройденная.
  Future<void> dragAcross(String id, int from, int to) async {
    await _showArea(id);
    final start = chartPointPosition(tester, _card(id), from);
    final end = chartPointPosition(tester, _card(id), to);
    await tester.timedDragFrom(
      start,
      end - start,
      const Duration(milliseconds: 500),
    );
    await settle();
  }

  /// Текст строки со значением выбранной точки (или подсказка).
  Future<String> infoText(String id) async {
    await show(id);
    final info = find.descendant(
      of: _card(id),
      matching: find.byKey(const Key('chart-info')),
    );
    return tester
            .widget<Text>(
              find.descendant(of: info, matching: find.byType(Text)),
            )
            .data ??
        '';
  }

  /// Выбор точки не меняет семантику (слой 5): после нажатия по-прежнему одна подпись `speech_text`, строка со значением и
  /// подсказка в дереве семантики не появляются, проверка карточки проходит. Возвращает замечания.
  Future<List<String>> checkSelection(
    String id, {
    required String title,
  }) async {
    // список ленивый: число построенных карточек зависит от прокрутки, поэтому считаем после показа графика
    await _showArea(id);
    final before = chartSemanticsNodeCount(tester);
    await tapPoint(id, 0);
    final after = chartSemanticsNodeCount(tester);
    final info = await infoText(id);
    final problems = [...checkChartCard(tester, _card(id), title: title)];
    if (find.bySemanticsLabel(info).evaluate().isNotEmpty) {
      problems.add(
        '«$title»: строка выбранной точки попала в дерево семантики',
      );
    }
    if (find.bySemanticsLabel(RegExp(chartSelectHint)).evaluate().isNotEmpty) {
      problems.add('«$title»: подсказка выбора попала в дерево семантики');
    }
    if (after != before) {
      problems.add(
        '«$title»: число подписей карточек изменилось после выбора точки',
      );
    }
    await tapPoint(id, 0); // снять выбор
    return problems;
  }

  /// Показывает карточку и проверяет её для слоя 5 (`checkChartCard`): одна подпись, график вне семантики, цвета текстов.
  Future<List<String>> check(String id, {required String title}) async {
    await show(id);
    return checkChartCard(tester, _card(id), title: title);
  }
}

/// Ключи деталей: открывающие кнопки на карточках и элементы самой детали. Только здесь; в слоях их нет (охрана:
/// test/integration_support/chart_reveal_guard_test.dart).
// «Кто должен» (receivables) с 2026-12-04 открывает экран «Долги», а не деталь графиков: в список деталей не входит.
const List<String> chartDetailIds = [
  'balance',
  'expenses',
  'payments',
  'profit',
];

/// Экран-деталь вкладки «Графики»: открыть из карточки, прочитать строки таблицы и график, вернуться. Деталь — тоже ленивый
/// список: каждое чтение сначала показывает нужный элемент (`revealChartCard`), Finder наружу не отдаётся.
class DetailReader {
  DetailReader(this.tester, this.settle, this.pump, this.cards);

  final WidgetTester tester;

  /// Ожидание кадров: в сквозном тесте `E2settle` и `E2e.pump` (со сторожем времени), в виджет-тесте `pumpAndSettle` и `pump`.
  final Future<void> Function() settle;
  final Future<void> Function(Duration) pump;
  final ChartReader cards;

  ScrollPosition get _position =>
      tester.state<ScrollableState>(find.byType(Scrollable).first).position;

  /// Открывает деталь [id] тапом по заголовку карточки: карточка сначала показывается, потом тап.
  Future<void> open(String id) async {
    await cards.show(id);
    final button = find.byKey(Key('detail-open-$id'));
    if (button.evaluate().length != 1) {
      fail('у карточки «$id» нет кнопки перехода в деталь');
    }
    await tester.tap(button);
    await settle();
    if (find.byKey(const Key('detail-title')).evaluate().length != 1) {
      fail('деталь «$id» не открылась');
    }
  }

  Future<void> top() => scrollListToTop(tester, settle);

  Future<void> bottom() async {
    _position.jumpTo(_position.maxScrollExtent);
    await settle();
  }

  /// Заголовок детали (экран прокручивается наверх).
  Future<String> titleText() async {
    await top();
    return tester.widget<Text>(find.byKey(const Key('detail-title'))).data ??
        '';
  }

  /// Подзаголовок детали («Данные на …», окно платежей); `null`, если его нет.
  Future<String?> subtitleText() async {
    await top();
    final f = find.byKey(const Key('detail-subtitle'));
    return f.evaluate().isEmpty ? null : tester.widget<Text>(f).data;
  }

  /// Деталь открыта не из карточки «Графиков» (например, с «Обзора»): на экране заголовок детали, панели вкладок нет.
  Future<void> expectOpened() async {
    if (find.byKey(const Key('detail-title')).evaluate().length != 1) {
      fail('деталь не открылась');
    }
    if (find.byType(AppNavBar).evaluate().isNotEmpty) {
      fail('на детали осталась панель вкладок');
    }
  }

  /// Подробностей на экране нет (нажатие по карточке без перехода ничего не открыло).
  void expectClosed() {
    if (find.byKey(const Key('detail-title')).evaluate().isNotEmpty) {
      fail('открылась деталь, хотя перехода быть не должно');
    }
  }

  /// Подпись кнопки «назад» («Графики» или «Обзор»): экран прокручивается наверх.
  Future<String> backLabelText() async {
    await top();
    return tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(const Key('detail-back')),
                matching: find.byType(Text),
              ),
            )
            .data ??
        '';
  }

  /// Есть ли в строке [index] шеврон «›» (строка ведёт дальше: у «Кто должен» корзина со списком должников).
  Future<bool> rowHasChevron(int index) async {
    final row = find.byKey(Key('detail-row-$index'));
    await revealChartCard(
      tester,
      row,
      name: 'деталь row-$index',
      settle: settle,
    );
    return find
        .descendant(of: row, matching: find.byIcon(Icons.chevron_right_rounded))
        .evaluate()
        .isNotEmpty;
  }

  /// Нажимает строку [index], которая ведёт дальше (корзина «Кто должен» → список должников): показ, тап, на экране новая деталь
  /// без панели вкладок. Заголовок новой детали читают через [titleText].
  Future<void> openRow(int index) async {
    await top();
    final before = find
        .byKey(const Key('detail-title'))
        .evaluate()
        .single
        .widget;
    final row = find.byKey(Key('detail-row-$index'));
    await revealChartCard(
      tester,
      row,
      name: 'деталь row-$index',
      settle: settle,
    );
    await tester.tap(row);
    await settle();
    await top();
    final titles = find.byKey(const Key('detail-title')).evaluate();
    if (titles.length != 1) {
      fail('строка $index не открыла деталь');
    }
    if (identical(titles.single.widget, before)) {
      fail('строка $index не сменила экран');
    }
    if (find.byType(AppNavBar).evaluate().isNotEmpty) {
      fail('на детали второго уровня осталась панель вкладок');
    }
  }

  /// Назад с детали второго уровня (список должников → «Кто должен»). Родительская деталь после возврата стоит там, где её
  /// оставили (прокрученной вниз), а список ленивый: заголовок не построен, пока список не вернули наверх. Поэтому сначала родителя
  /// показывают (`top`: фокус снимается, список наверх, положение проверяется), потом проверяют, что показан именно он: заголовок
  /// один, это не заголовок уходившей детали (другой виджет), а с [parentTitle] ещё и его текст; панели вкладок по-прежнему нет.
  /// Отличается от [back], который ждёт возврата на вкладку или «Обзор».
  Future<void> backToParent({String? parentTitle}) async {
    await top();
    final child = find
        .byKey(const Key('detail-title'))
        .evaluate()
        .single
        .widget;
    await tester.tap(find.byKey(const Key('detail-back')));
    await settle();
    await top(); // родитель мог вернуться прокрученным вниз: показать, и только потом читать
    final titles = find.byKey(const Key('detail-title')).evaluate();
    if (titles.length != 1) {
      fail(
        'после «назад» нет родительской детали (заголовков на экране ${titles.length})',
      );
    }
    if (identical(titles.single.widget, child)) {
      fail(
        'после «назад» остался тот же экран: родительская деталь не показана',
      );
    }
    if (parentTitle != null &&
        (titles.single.widget as Text).data != parentTitle) {
      fail('после «назад» показана не та деталь: ожидался «$parentTitle»');
    }
    if (find.byType(AppNavBar).evaluate().isNotEmpty) {
      fail('после «назад» в родительскую деталь появилась панель вкладок');
    }
  }

  /// Подпись для чтения с экрана у строки [index] (одной фразой) и признак кнопки с подсказкой.
  Future<({String label, String hint, bool isButton})> rowSemantics(
    int index,
  ) async {
    final row = find.byKey(Key('detail-row-$index'));
    await revealChartCard(
      tester,
      row,
      name: 'деталь row-$index',
      settle: settle,
    );
    final data = tester.getSemantics(row).getSemanticsData();
    return (
      label: data.label,
      hint: data.hint,
      isButton: data.flagsCollection.isButton,
    );
  }

  /// Назад кнопкой: деталь ушла, панель вкладок вернулась.
  Future<void> back() async {
    await top();
    await tester.tap(find.byKey(const Key('detail-back')));
    await settle();
    if (find.byKey(const Key('detail-title')).evaluate().isNotEmpty) {
      fail('после «назад» деталь осталась на экране');
    }
    if (find.byType(AppNavBar).evaluate().length != 1) {
      fail('после «назад» панели вкладок нет');
    }
  }

  /// Строка таблицы [index] (или элемент с ключом `detail-<имя>`): показ, затем каждый текст из [texts] внутри неё.
  Future<void> expectRow(
    int index,
    List<String> texts, {
    required String reason,
  }) => expectKeyed('row-$index', texts, reason: reason);

  Future<void> expectKeyed(
    String name,
    List<String> texts, {
    required String reason,
  }) async {
    final row = find.byKey(Key('detail-$name'));
    await revealChartCard(tester, row, name: 'деталь $name', settle: settle);
    for (final text in texts) {
      expect(
        find.descendant(of: row, matching: find.text(text)),
        findsOneWidget,
        reason: reason,
      );
    }
  }

  /// Есть ли в детали (по всему списку, сверху вниз) хоть один виджет, найденный [what]: нужна для проверки, что график при
  /// крупном шрифте заменён, а не просто не построен ленивым списком.
  Future<bool> anywhere(Finder Function() what) async {
    await top();
    var found = false;
    var guard = 0;
    while (guard++ < revealChartMaxSteps) {
      if (what().evaluate().isNotEmpty) found = true;
      final p = _position;
      if (p.pixels >= p.maxScrollExtent) break;
      p.jumpTo(
        (p.pixels + p.viewportDimension * 0.8).clamp(0, p.maxScrollExtent),
      );
      await settle();
    }
    await top();
    return found;
  }

  Future<bool> hasLine() => anywhere(() => find.byType(LineChartView));
  Future<bool> hasBars() => anywhere(() => find.byType(BarChartView));

  Finder get _chart => find.byKey(const Key('detail-chart'));

  Future<void> _showArea() async {
    await revealChartCard(
      tester,
      _chart,
      name: 'график детали',
      settle: settle,
    );
    final area = find.descendant(
      of: _chart,
      matching: find.byKey(const Key('chart-area')),
    );
    if (area.evaluate().length != 1) {
      fail('в детали нет графика с выбором точки');
    }
    await Scrollable.ensureVisible(
      tester.element(area),
      alignment: 0.3,
      duration: Duration.zero,
    );
    await settle();
  }

  /// Нажатие на точку (группу) графика детали.
  Future<void> tapPoint(int index) async {
    await _showArea();
    await tester.tapAt(chartPointPosition(tester, _chart, index));
    await settle();
  }

  /// Движение пальца вдоль графика детали от точки [from] до точки [to].
  Future<void> dragAcross(int from, int to) async {
    await _showArea();
    final start = chartPointPosition(tester, _chart, from);
    final end = chartPointPosition(tester, _chart, to);
    await tester.timedDragFrom(
      start,
      end - start,
      const Duration(milliseconds: 500),
    );
    await settle();
  }

  /// Строка со значением выбранной точки графика детали (или подсказка).
  Future<String> infoText() async {
    await revealChartCard(
      tester,
      _chart,
      name: 'график детали',
      settle: settle,
    );
    final info = find.descendant(
      of: _chart,
      matching: find.byKey(const Key('chart-info')),
    );
    return tester
            .widget<Text>(
              find.descendant(of: info, matching: find.byType(Text)),
            )
            .data ??
        '';
  }

  /// Выбор точки в детали не добавляет узлов семантики (слой 5).
  Future<List<String>> checkSelection({required String title}) async {
    await tapPoint(0);
    final info = await infoText();
    final problems = <String>[
      if (find.bySemanticsLabel(info).evaluate().isNotEmpty)
        '«$title»: строка выбранной точки попала в дерево семантики',
      if (find.bySemanticsLabel(RegExp(chartSelectHint)).evaluate().isNotEmpty)
        '«$title»: подсказка выбора попала в дерево семантики',
    ];
    final spoken = find.byType(ChartSemantics);
    if (spoken.evaluate().length != 1) {
      problems.add(
        '«$title»: подписей для чтения вслух ${spoken.evaluate().length}, нужна одна',
      );
    }
    await tapPoint(0);
    return problems;
  }

  /// Пометка «Шкала не с нуля» в детали остатка: есть ли она (карточка графика сначала показывается; при крупном шрифте карточки
  /// с графиком нет, и пометки тоже).
  Future<void> expectAxisNote({required bool present}) async {
    final card = find.byKey(const Key('detail-chart'));
    if (!present && !await hasLine()) {
      return;
    }
    await revealChartCard(tester, card, name: 'график детали', settle: settle);
    expect(
      find.descendant(of: card, matching: find.text(axisNotZeroNote)),
      present ? findsOneWidget : findsNothing,
      reason: 'пометка «Шкала не с нуля» в детали остатка',
    );
  }

  /// Ряд линии остатка (карточка графика сначала показывается).
  Future<List<int?>> lineValues() async {
    final card = find.byKey(const Key('detail-chart'));
    await revealChartCard(tester, card, name: 'график детали', settle: settle);
    return tester
        .widget<LineChartView>(
          find.descendant(of: card, matching: find.byType(LineChartView)),
        )
        .values;
  }

  /// Группы столбцов (карточка графика сначала показывается).
  Future<List<BarGroup>> barGroups() async {
    final card = find.byKey(const Key('detail-chart'));
    await revealChartCard(tester, card, name: 'график детали', settle: settle);
    return tester
        .widget<BarChartView>(
          find.descendant(of: card, matching: find.byType(BarChartView)),
        )
        .groups;
  }

  /// Переключатель месяца расходов: выбрать «прошлый» ([last]) или «этот»; для прошлого ждёт загрузки его Cubit.
  Future<void> chooseMonth({required bool last}) async {
    await top();
    final key = Key(last ? 'month-last' : 'month-this');
    if (find.byKey(key).evaluate().length != 1) {
      fail('нет кнопки выбора месяца');
    }
    await tester.tap(find.byKey(key));
    await settle();
    if (!last) return;
    final end = DateTime.now().add(const Duration(seconds: 30));
    while (true) {
      final Section<ExpensesChart> state = tester
          .element(find.byKey(const Key('detail-title')))
          .read<ExpensesLastMonthCubit>()
          .state;
      if (state.data == null && state.failure != null) {
        fail('расходы за прошлый месяц: ошибка');
      }
      if (state.data != null && !state.loading) break;
      if (DateTime.now().isAfter(end)) {
        fail('расходы за прошлый месяц не загрузились за 30 с');
      }
      await pump(const Duration(milliseconds: 200));
    }
    await settle();
  }

  /// Кнопка выбора месяца отмечена как выбранная (залита акцентом).
  Future<bool> monthChosen({required bool last}) async {
    await top();
    return find
        .descendant(
          of: find.byKey(Key(last ? 'month-last' : 'month-this')),
          matching: find.byType(FilledButton),
        )
        .evaluate()
        .isNotEmpty;
  }

  /// Проверка детали для слоя 5 (нужна включённая семантика, экран прокручен наверх): одна подпись `speech_text` без дочерних
  /// узлов, графики и полосы без своих узлов, заголовок и кнопка «назад», у каждой построенной строки таблицы подпись, цвет
  /// текстов к фону карточки и страницы расчётом.
  Future<List<String>> check({
    required String title,
    String backLabel = backToChartsLabel,
  }) async {
    await top();
    final problems = <String>[];
    final spoken = find.byType(ChartSemantics);
    if (spoken.evaluate().length != 1) {
      return [
        '«$title»: подписей для чтения вслух (ChartSemantics) ${spoken.evaluate().length}, нужна одна',
      ];
    }
    final spokenWidget = tester.widget<ChartSemantics>(spoken);
    final speech = spokenWidget.spoken;
    if (spokenWidget.speech.trim().isEmpty) {
      problems.add('«$title»: подпись для чтения вслух пуста');
    }
    SemanticsNode node;
    try {
      node = tester.getSemantics(spoken);
    } on Object {
      return [...problems, '«$title»: у подписи нет узла семантики'];
    }
    final data = node.getSemanticsData();
    if (data.identifier != chartSemanticsId) {
      problems.add(
        '«$title»: у узла подписи нет идентификатора $chartSemanticsId',
      );
    }
    if (data.label != speech) {
      problems.add('«$title»: подпись узла не равна speech_text');
    }
    if (node.childrenCount != 0) {
      problems.add(
        '«$title»: у подписи ${node.childrenCount} дочерних узлов семантики',
      );
    }
    // холст графика закрыт ExcludeSemantics (своего узла нет); полоса статей и долгов лежит внутри подписи, её узел — узел подписи
    for (final type in <Type>[LineChartView, BarChartView]) {
      final found = find.byType(type);
      for (var i = 0; i < found.evaluate().length; i++) {
        final excluded = find.descendant(
          of: found.at(i),
          matching: find.byType(ExcludeSemantics),
        );
        if (excluded.evaluate().isEmpty) {
          problems.add(
            '«$title»: $type не закрыт от дерева семантики (ExcludeSemantics)',
          );
        }
      }
    }
    final strips = find.byType(SegmentedBar);
    for (var i = 0; i < strips.evaluate().length; i++) {
      if (tester.getSemantics(strips.at(i)).id != node.id) {
        problems.add('«$title»: полоса имеет собственный узел семантики');
      }
    }
    final heading = find.byKey(const Key('detail-title'));
    if (!isSemantics(isHeader: true)
        .matches(tester.getSemantics(heading), <dynamic, dynamic>{})) {
      problems.add('«$title»: заголовок детали не помечен как заголовок');
    }
    final back = find.byKey(const Key('detail-back'));
    // подпись кнопки «назад» зависит от того, откуда открыта деталь: «Назад к графикам» (с вкладки), «Назад к обзору» (с «Обзора»)
    // или «Назад к «Кто должен»» (список должников); вызывающий называет ожидаемую
    if (tester.getSemantics(back).getSemanticsData().label != backLabel) {
      problems.add('«$title»: у кнопки «назад» нет подписи «$backLabel»');
    }
    final size = tester.getSize(back);
    if (size.width < 48 || size.height < 48) {
      problems.add(
        '«$title»: область нажатия «назад» ${size.width.round()}×${size.height.round()}, нужно не меньше 48',
      );
    }
    final rows = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('detail-row-'),
    );
    for (var i = 0; i < rows.evaluate().length; i++) {
      try {
        if (tester
            .getSemantics(rows.at(i))
            .getSemanticsData()
            .label
            .trim()
            .isEmpty) {
          problems.add('«$title»: у строки таблицы ${i + 1} нет подписи');
        }
      } on Object {
        // строка вне видимой части: узла нет
      }
    }
    final page = Theme.of(tester.element(find.byType(ChartDetailPage)))
        .scaffoldBackgroundColor;
    final texts = find.descendant(
      of: find.byType(ChartDetailPage),
      matching: find.byType(Text),
    );
    for (var i = 0; i < texts.evaluate().length; i++) {
      final element = texts.evaluate().elementAt(i);
      final widget = element.widget as Text;
      final shown = widget.data ?? widget.textSpan?.toPlainText() ?? '';
      if (shown.trim().isEmpty) continue;
      final color = DefaultTextStyle.of(element).style
          .merge(widget.style)
          .color;
      if (color == null || color.a != 1) {
        problems.add('«$title»: у текста ${i + 1} цвет не задан непрозрачным');
        continue;
      }
      // текст на залитой кнопке (выбранный месяц) считается к цвету кнопки, остальной — к белой карточке и к фону страницы
      final onFilledButton = find
          .ancestor(
            of: find.byWidget(widget),
            matching: find.byType(FilledButton),
          )
          .evaluate()
          .isNotEmpty;
      final palette = AppPalette.of(
        Theme.of(tester.element(find.byType(ChartDetailPage))).brightness,
      );
      final worst = onFilledButton
          ? wcagContrast(color, palette.accentFill)
          : [
              wcagContrast(color, palette.card),
              wcagContrast(color, page),
            ].reduce((a, b) => a < b ? a : b);
      if (worst < chartTextMinContrast) {
        problems.add(
          '«$title»: текст ${i + 1}: ${worst.toStringAsFixed(2)}:1, нужно не меньше 4.5:1',
        );
      }
    }
    return problems;
  }
}

/// Метрики графиков в счёте запросов слоя 1 (имена для хоста `server_log_count charts_<имя>` и для сообщений).
const List<String> chartMetricNames = [
  'balance',
  'cashflow',
  'expenses',
  'receivables',
  'payments',
  'debtors',
];

/// Число запросов `/v1/charts/series` по каждой метрике на сейчас: [count] — запрос числа у хоста по имени `charts_<метрика>`.
Future<Map<String, int>> chartRequestCounts(
  Future<int> Function(String name) count,
) async => {
  for (final metric in chartMetricNames) metric: await count('charts_$metric'),
};

/// Сравнивает приращение запросов по метрикам (`after` минус `before`) с ожидаемым [expected] (метрики без записи ждут 0).
/// Возвращает `null`, если всё совпало, иначе строку из названий метрик и чисел «получено/ожидалось» без значений и токенов.
String? chartCountsMismatch(
  Map<String, int> before,
  Map<String, int> after,
  Map<String, int> expected,
) {
  final parts = <String>[];
  final bad = <String>[];
  for (final metric in chartMetricNames) {
    final got = (after[metric] ?? 0) - (before[metric] ?? 0);
    final want = expected[metric] ?? 0;
    parts.add('$metric $got/$want');
    if (got != want) bad.add(metric);
  }
  if (bad.isEmpty) return null;
  return 'запросы графиков по метрикам (получено/ожидалось): ${parts.join(', ')}; не сошлись: ${bad.join(', ')}';
}

/// Положение точки (группы) [index] графика внутри [scope] (карточка или деталь) в координатах окна: у линии точка ряда, у
/// столбцов середина места группы, по вертикали середина области рисования. Раскладка та же функция, что у рисования.
Offset chartPointPosition(WidgetTester tester, Finder scope, int index) {
  final area = find.descendant(
    of: scope,
    matching: find.byKey(const Key('chart-area')),
  );
  if (area.evaluate().length != 1) {
    fail(
      'в области нет ровно одного графика для выбора точки (${area.evaluate().length})',
    );
  }
  final size = tester.getSize(area);
  final context = tester.element(area);
  final scaler = MediaQuery.textScalerOf(context);
  final style = chartAxisStyle(context)
      .copyWith(color: ChartPalette.of(Theme.of(context).brightness).axisText);
  final origin = tester.getTopLeft(area);
  final line = find.descendant(of: scope, matching: find.byType(LineChartView));
  if (line.evaluate().isNotEmpty) {
    final view = tester.widget<LineChartView>(line);
    final layout = lineChartLayout(
      size: size,
      values: view.values,
      textScaler: scaler,
      labelStyle: style,
      showAxis: view.showAxis,
      zeroBased: view.zeroBased,
    );
    final plot = layout.geometry.plot;
    final x =
        layout.geometry.points[index]?.dx ??
        (view.values.length == 1
            ? plot.center.dx
            : plot.left + plot.width * index / (view.values.length - 1));
    return origin + Offset(x, plot.center.dy);
  }
  final bars = tester.widget<BarChartView>(
    find.descendant(of: scope, matching: find.byType(BarChartView)),
  );
  final layout = barChartLayout(
    size: size,
    groups: [for (final g in bars.groups) g.values],
    textScaler: scaler,
    labelStyle: style,
    showAxis: bars.showAxis,
  );
  return origin +
      Offset(layout.geometry.centers[index], layout.geometry.plot.center.dy);
}
