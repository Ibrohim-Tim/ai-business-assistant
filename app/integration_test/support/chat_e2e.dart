// Помощники слоёв симулятора для чата «ИИ» (этап 6): вкладка, вопрос набором и чипом, ожидание ответа, сверка с независимым расчётом
// по демо-данным, пустой чат, порядок чтения. Правила те же, что у e2e_support.dart: print запрещён, коды и токены в сообщения не попадают.
//
// Что считается эталоном. Числа ответов («Остаток на счетах», «Нам должны») сверяются с расчётом по строкам генератора демо-датасета
// (`cmd/chartref`, он уже лежит в `REFERENCE_FILE` как `charts`): остаток — последняя точка ряда остатка, долг — сумма итогов корзин
// списка должников. Ответ сервера чата через эти же отчёты не проходит, поэтому совпадение что-то доказывает.
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:app/core/time/data_staleness.dart' show isDataStale;
import 'package:app/features/chat/domain/chat_chips.dart';
import 'package:app/features/chat/ui/chat_bubbles.dart'
    show ChatAnswerBubble, ChatErrorBubble, ChatQuestionBubble, chatMinTarget;
import 'package:app/features/chat/ui/chat_screen.dart'
    show chatInputHint, chatStaleText, chatTitle;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/layout_checks.dart';
import 'e2e_support.dart';

const int _nbspCode = 0x00A0;
const int _minusCode = 0x2212;
const int _rubleCode = 0x20BD;

/// Сумма так, как её печатает сервер (`format.Rubles`): рубли с округлением половин от нуля, разряды и «₽» через неразрывный пробел,
/// настоящий минус. Написана отдельно от кода приложения: приложение показывает строку сервера как есть.
String chatRubles(int kopecks) {
  final nbsp = String.fromCharCode(_nbspCode);
  final abs = kopecks.abs();
  final rub = (abs + 50) ~/ 100;
  final digits = rub.toString();
  final out = StringBuffer();
  if (kopecks < 0 && rub != 0) out.write(String.fromCharCode(_minusCode));
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(nbsp);
    out.write(digits[i]);
  }
  out
    ..write(nbsp)
    ..write(String.fromCharCode(_rubleCode));
  return out.toString();
}

/// Числа независимого расчёта, с которыми сверяются ответы чата.
class ChatReference {
  const ChatReference({
    required this.balanceKopecks,
    required this.receivablesKopecks,
    required this.asOf,
  });

  /// Из блока `charts` файла эталона запускателя.
  factory ChatReference.fromCharts(Map<String, dynamic> charts) {
    final balance = (charts['balance'] as List).cast<Map<String, dynamic>>();
    final receivables = charts['receivables'] as Map<String, dynamic>;
    final debtors = (receivables['debtors'] as Map).values.cast<Map>();
    final total = debtors.fold<int>(0, (sum, d) => sum + (d['total'] as int));
    // сумма итогов корзин из независимого расчёта обязана совпасть с итогом, который запускатель взял из ответа графика
    if (total != receivables['total']) {
      throw StateError('эталон: итоги корзин не сходятся с общим итогом');
    }
    return ChatReference(
      balanceKopecks: balance.last['value_kopecks'] as int,
      receivablesKopecks: total,
      asOf: CalendarDate.tryParse(charts['as_of'] as String)!,
    );
  }

  final int balanceKopecks;
  final int receivablesKopecks;
  final CalendarDate asOf;

  /// Устарели ли данные на сегодняшнюю дату по Москве (то же правило трёх суток, что у «Обзора»).
  bool get stale => isDataStale(asOf, const AppClock.system().moscowToday());
}

/// Подписи вопросов, которые задают слои. Чип — стартовый из `chat_chips.dart` (подпись берётся оттуда, не дублируется).
final String chatChipBalance = chatChipGroups.first.chips.first.label;
const String chatTypedReceivables = 'Кто мне должен';
const String chatTypedBalance = 'Сколько на счетах';

/// Лента чата (первый прокручиваемый виджет экрана чата).
Finder chatListScrollable() => find
    .descendant(
      of: find.byKey(const Key('chat-screen')),
      matching: find.byType(Scrollable),
    )
    .first;

/// Находит [target] в ленте чата и приводит его в видимую часть: список ленивый, и то, что за краем (с запасом кэша или дальше),
/// не построено. Сначала лента листается к концу (заголовки групп чипов лежат ниже приветствия), потом, если не нашлось, к началу.
/// Текст заголовка по `find.text` здесь не ищется: тот же текст («Сроки») стоит и на панели вкладок.
Future<void> revealInChatList(
  WidgetTester tester,
  Finder target, {
  required String name,
  required Future<void> Function(Duration) pump,
}) async {
  Future<bool> scrollUntilBuilt(double dy, int steps) async {
    for (var i = 0; i < steps && target.evaluate().isEmpty; i++) {
      final position = tester
          .state<ScrollableState>(chatListScrollable())
          .position;
      final before = position.pixels;
      await tester.drag(chatListScrollable(), Offset(0, dy));
      await pump(const Duration(milliseconds: 120));
      // лента дошла до края и не сдвинулась: в эту сторону дальше искать нечего
      if ((position.pixels - before).abs() < 0.5) {
        break;
      }
    }
    return target.evaluate().isNotEmpty;
  }

  if (target.evaluate().isEmpty) {
    final found =
        await scrollUntilBuilt(-160, 60) || await scrollUntilBuilt(160, 120);
    expect(found, isTrue, reason: 'в ленте чата не нашлось: $name');
  }
  await tester.ensureVisible(target);
  await pump(const Duration(milliseconds: 120));
}

/// Возвращает ленту чата к началу (снимки и эталоны идут с верха ленты).
Future<void> scrollChatListToTop(
  WidgetTester tester, {
  required Future<void> Function(Duration) pump,
}) async {
  final position = tester.state<ScrollableState>(chatListScrollable()).position;
  position.jumpTo(position.minScrollExtent);
  await pump(const Duration(milliseconds: 120));
}

extension ChatE2e on E2e {
  Finder get chatScreen => find.byKey(const Key('chat-screen'));
  Finder get chatInput => find.byKey(const Key('chat-input'));
  Finder get chatSend => find.byKey(const Key('chat-send'));
  Finder get chatRetry => find.byKey(const Key('chat-retry'));
  Finder get chatGreeting => find.byKey(const Key('chat-greeting'));
  Finder get chatLoading => find.byKey(const Key('chat-loading'));
  Finder get chatHeadlines => find.byKey(const Key('chat-headline-value'));

  /// Тексты чата не обрезаны и не выходят за экран. Предел в четыре строки у поля ввода намеренный, а подсказку «Напишите вопрос»
  /// Material наследует от него (`hintMaxLines` равен `maxLines` поля): общая проверка пропускает ровно этот текст, а подсказка
  /// проверяется отдельно (есть, предел 4, не обрезана ни числом строк, ни многоточием; на 320 pt и максимальном шрифте то же самое
  /// доказывает виджет-тест `chat_screen_test.dart`). Остальные тексты проверяются как везде. Подсказка есть только у пустого поля.
  void expectChatNotClipped(double width) {
    expectNothingClipped(tester, width, skipLimits: {chatInputHint});
    final field = tester.widget<TextField>(chatInput);
    if (field.controller?.text.isEmpty ?? true) {
      expectFieldHintIntact(
        tester,
        field: chatInput,
        hint: chatInputHint,
        fieldMaxLines: 4,
      );
    }
  }

  /// Сколько пузырей ответа (с цифрой и без) и ошибок в ленте сейчас построено.
  int chatReplyCount() =>
      find.byType(ChatAnswerBubble).evaluate().length +
      find.byType(ChatErrorBubble).evaluate().length;

  /// Открывает вкладку «ИИ» и ждёт экран чата.
  Future<void> openChatTab() async {
    await tester.tap(find.byKey(const Key('nav-ИИ')));
    await settle();
    await pumpUntil(chatScreen);
  }

  /// Ищет [target] в ленте чата и показывает его ([revealInChatList]).
  Future<void> chatReveal(Finder target, {required String name}) =>
      revealInChatList(tester, target, name: name, pump: pump);

  /// Пустой чат: заголовок, приветствие, четыре группы стартовых чипов, ни одного вопроса и ответа. Заголовки групп ищутся по
  /// ключам внутри ленты и с прокруткой до каждого (лента ленивая, на крупном шрифте группы не построены; текст «Сроки» стоит и на
  /// панели вкладок, поэтому по тексту его искать нельзя). В конце лента возвращается к началу: за проверкой идёт снимок.
  Future<void> expectChatEmpty({required String where}) async {
    expect(chatScreen, findsOneWidget, reason: '$where: экран чата');
    expect(find.text(chatTitle), findsOneWidget, reason: '$where: заголовок');
    await scrollChatListToTop(tester, pump: pump);
    expect(chatGreeting, findsOneWidget, reason: '$where: приветствие');
    for (final group in chatChipGroups) {
      final title = find.byKey(ValueKey('chat-group-${group.title}'));
      await chatReveal(title, name: 'заголовок группы «${group.title}»');
      expect(
        title,
        findsOneWidget,
        reason: '$where: заголовок группы «${group.title}» в ленте',
      );
      expect(
        tester.widget<Text>(title).data,
        group.title,
        reason: '$where: текст заголовка группы',
      );
    }
    expect(
      find.byType(ChatQuestionBubble),
      findsNothing,
      reason: '$where: вопросов в ленте нет',
    );
    expect(chatReplyCount(), 0, reason: '$where: ответов в ленте нет');
    expect(chatLoading, findsNothing, reason: '$where: «Ищу ответ» нет');
    await scrollChatListToTop(tester, pump: pump);
    await settle();
  }

  /// Ждёт, пока в ленте станет больше [before] ответов или ошибок (по часам реального времени).
  Future<void> waitChatReply({required int before, int seconds = 25}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (chatReplyCount() <= before) {
      if (DateTime.now().isAfter(end)) {
        fail('в чате не появился ответ или ошибка за $seconds с');
      }
      await pump(const Duration(milliseconds: 200));
    }
    await settle();
  }

  /// Ждёт, пока в ленте будет не меньше [count] пузырей с главной цифрой (после «Повторить» ответ заменяет ошибку).
  Future<void> waitChatHeadlines(int count, {int seconds = 25}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (chatHeadlines.evaluate().length < count) {
      if (DateTime.now().isAfter(end)) {
        fail('в чате не набралось $count ответов с цифрой за $seconds с');
      }
      await pump(const Duration(milliseconds: 200));
    }
    await settle();
  }

  /// Снимает фокус с поля ввода: снимки и переход на другую вкладку идут при закрытой клавиатуре.
  Future<void> chatUnfocus() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await settle();
  }

  /// Задаёт вопрос набором в поле и кнопкой отправки; возвращает число ответов до вопроса (для [waitChatReply]).
  /// Ждёт ответа, только если [wait].
  Future<int> chatAsk(String question, {bool wait = true}) async {
    final before = chatReplyCount();
    await tester.ensureVisible(chatInput);
    // Ввод как у поля кода (`typeCode`): нажатие на поле, текст в открытое соединение с вводом, сверка длины, до трёх попыток с WARN.
    // Голый `tester.enterText` в слоях запрещён охраной (на симуляторе без нажатия текст не вводился), поэтому здесь
    // `testTextInput.enterText` после нажатия и `showKeyboard` (охрана: chat_e2e_test.dart, «ввод в поле чата»).
    final expectedLength = question.runes.length;
    for (var attempt = 1; attempt <= 3; attempt++) {
      await tester.tap(chatInput);
      await pump(const Duration(milliseconds: 150));
      await tester.showKeyboard(chatInput);
      tester.testTextInput.enterText(question);
      await pump(const Duration(milliseconds: 300));
      final length = tester
          .widget<TextField>(chatInput)
          .controller!
          .text
          .runes
          .length;
      if (length == expectedLength) break;
      progress(
        'WARN ввод в чате: попытка $attempt не сработала, длина в поле $length из $expectedLength',
      );
      if (attempt == 3) {
        fail('ошибка теста: вопрос не вписался в поле чата за 3 попытки');
      }
    }
    expect(
      tester.widget<IconButton>(chatSend).onPressed,
      isNotNull,
      reason: 'кнопка отправки открыта после набора',
    );
    await tester.tap(chatSend);
    await pump(const Duration(milliseconds: 200));
    if (wait) await waitChatReply(before: before);
    await chatUnfocus();
    return before;
  }

  /// Нажимает чип с подписью [label] (стартовый или продолжение под последним ответом).
  Future<int> chatTapChip(String label, {bool wait = true}) async {
    final before = chatReplyCount();
    final chip = find.widgetWithText(InkWell, label).last;
    await chatReveal(chip, name: 'чип «$label»');
    await tester.ensureVisible(chip);
    await pump(const Duration(milliseconds: 200));
    await tester.tap(chip);
    await pump(const Duration(milliseconds: 200));
    if (wait) await waitChatReply(before: before);
    return before;
  }

  /// Главная цифра последнего ответа (текст как есть).
  Future<String> chatLastHeadline() async {
    final last = chatHeadlines.last;
    await chatReveal(last, name: 'главная цифра ответа');
    return tester.widget<Text>(chatHeadlines.last).data!;
  }

  /// Ответ «Сколько на счетах»: подпись и цифра остатка равны расчёту по генератору.
  Future<void> expectChatBalanceAnswer(
    ChatReference ref, {
    required String where,
  }) async {
    expect(
      await chatLastHeadline(),
      chatRubles(ref.balanceKopecks),
      reason: '$where: остаток в ответе равен расчёту по демо-данным',
    );
    await expectChatDataLine(ref, where: where);
  }

  /// Ответ «Кто мне должен»: общий долг в ответе равен сумме итогов корзин из расчёта по генератору.
  Future<void> expectChatReceivablesAnswer(
    ChatReference ref, {
    required String where,
  }) async {
    expect(
      await chatLastHeadline(),
      chatRubles(ref.receivablesKopecks),
      reason: '$where: общий долг в ответе равен расчёту по демо-данным',
    );
    await expectChatDataLine(ref, where: where);
  }

  /// «Данные на …» с датой последнего снимка и плашка над ответом по правилу трёх суток.
  Future<void> expectChatDataLine(
    ChatReference ref, {
    required String where,
  }) async {
    final line = find.byKey(const Key('chat-data-line')).last;
    await chatReveal(line, name: 'строка «Данные на …»');
    final text = tester.widget<Text>(line).data!;
    // неразрывные пробелы в датах у сервера и приложения расставлены по-разному: сравнение идёт по словам
    String words(String s) => s.replaceAll(String.fromCharCode(_nbspCode), ' ');
    final long = words(formatLongDate(ref.asOf));
    expect(
      text.startsWith('Данные на '),
      isTrue,
      reason: '$where: строка начинается с «Данные на »',
    );
    expect(
      words(text).contains(long),
      isTrue,
      reason: '$where: в строке дата последнего снимка $long',
    );
    final plate = find.text(chatStaleText(text));
    expect(
      plate,
      ref.stale ? findsWidgets : findsNothing,
      reason: '$where: плашка «они старше трёх дней» по правилу трёх суток',
    );
  }

  /// Подписи семантики в порядке чтения VoiceOver (обход, как его строит система). Нужна включённая семантика
  /// (`tester.ensureSemantics()`).
  List<String> chatReadingOrder() => [
    for (final node in tester.semantics.simulatedAccessibilityTraversal())
      node.label,
  ];

  /// Порядок чтения: «Вы спросили: …» и сразу за ним «Ответ: …» (после вопроса, а не раньше: в ленте могут быть прежние ответы),
  /// вопрос читается одним узлом.
  void expectChatReadingOrder({
    required String question,
    required String where,
  }) {
    final labels = chatReadingOrder();
    final asked = labels.indexWhere((l) => l == 'Вы спросили: $question');
    expect(asked, isNonNegative, reason: '$where: есть «Вы спросили: …»');
    final answered = labels.indexWhere(
      (l) => l.startsWith('Ответ: '),
      asked + 1,
    );
    expect(
      answered,
      isNonNegative,
      reason: '$where: «Ответ: …» читается после вопроса',
    );
    expect(
      labels.where((l) => l == 'Вы спросили: $question').length,
      1,
      reason: '$where: вопрос в одном узле',
    );
    expect(
      labels
          .sublist(asked + 1, answered)
          .where((l) => l.startsWith('Вы спросили: ')),
      isEmpty,
      reason: '$where: между вопросом и его ответом нет другого вопроса',
    );
  }

  /// Цели касания чата не меньше 44 pt: кнопка отправки и каждый стартовый чип или чип-продолжение, построенный сейчас.
  void expectChatTargets({required String where}) {
    final send = tester.getSize(chatSend);
    expect(
      send.shortestSide,
      greaterThanOrEqualTo(chatMinTarget),
      reason: '$where: кнопка отправки не меньше 44 pt',
    );
    final chips = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('chat-chip-'),
    );
    for (final element in chips.evaluate()) {
      final size = element.size!;
      expect(
        size.height,
        greaterThanOrEqualTo(chatMinTarget),
        reason:
            '$where: высота чипа ${(element.widget.key! as ValueKey<String>).value}',
      );
      expect(
        size.width,
        greaterThanOrEqualTo(chatMinTarget),
        reason: '$where: ширина чипа',
      );
    }
  }
}
