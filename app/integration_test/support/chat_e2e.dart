// Помощники слоёв симулятора для чата «ИИ» (этап 6): вкладка, вопрос набором и чипом, ожидание ответа, сверка с независимым расчётом
// по демо-данным, пустой чат, порядок чтения. Правила те же, что у e2e_support.dart: print запрещён, коды и токены в сообщения не попадают.
//
// Что считается эталоном. Числа ответов («Остаток на счетах», «Нам должны») сверяются с расчётом по строкам генератора демо-датасета
// (`cmd/chartref`, он уже лежит в `REFERENCE_FILE` как `charts`): остаток — последняя точка ряда остатка, долг — сумма итогов корзин
// списка должников. Ответ сервера чата через эти же отчёты не проходит, поэтому совпадение что-то доказывает.
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:app/core/time/data_staleness.dart' show isDataStale;
import 'package:app/features/chat/bloc/chat_cubit.dart';
import 'package:app/features/chat/bloc/chat_state.dart';
import 'package:app/features/chat/domain/chat_chips.dart';
import 'package:app/features/chat/ui/chat_bubbles.dart'
    show ChatQuestionBubble, chatMinTarget;
import 'package:app/features/chat/ui/chat_messages.dart' show chatFailureText;
import 'package:app/features/chat/ui/chat_screen.dart'
    show chatInputHint, chatStaleText, chatTitle;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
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

/// Прокручиваемые области ленты чата (внутри самого экрана чата; пусто, пока ленты нет).
Finder chatScrollables() => find.descendant(
  of: find.byKey(const Key('chat-screen')),
  matching: find.byType(Scrollable),
);

/// Лента чата (первый прокручиваемый виджет экрана чата). Вызывать, когда лента уже есть: [chatScrollables] не пуст.
Finder chatListScrollable() => chatScrollables().first;

/// Ждёт, пока в дереве появится лента чата (после смены вкладки или пересоздания экрана её ещё может не быть).
Future<void> _awaitChatScrollable(
  WidgetTester tester, {
  required Future<void> Function(Duration) pump,
  required String name,
}) async {
  for (var i = 0; i < 25 && chatScrollables().evaluate().isEmpty; i++) {
    await pump(const Duration(milliseconds: 200));
  }
  if (chatScrollables().evaluate().isEmpty) {
    fail('ленты чата нет, прокручивать некуда: $name');
  }
}

/// Находит [target] в ленте чата и приводит его в видимую часть: список ленивый, и то, что за краем (с запасом кэша или дальше),
/// не построено. Сначала лента листается к концу (заголовки групп чипов лежат ниже приветствия), потом, если не нашлось, к началу.
/// Текст заголовка по `find.text` здесь не ищется: тот же текст («Сроки») стоит и на панели вкладок. [target] не должен быть
/// `.first` или `.last` другого искателя: у пустого результата они бросают `Bad state: No element`, а не возвращают «не найдено»;
/// выбор `.last` делается после этого вызова.
Future<void> revealInChatList(
  WidgetTester tester,
  Finder target, {
  required String name,
  required Future<void> Function(Duration) pump,
}) async {
  await _awaitChatScrollable(tester, pump: pump, name: name);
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
  await tester.ensureVisible(target.first);
  await pump(const Duration(milliseconds: 120));
}

/// Возвращает ленту чата к началу (снимки и эталоны идут с верха ленты).
Future<void> scrollChatListToTop(
  WidgetTester tester, {
  required Future<void> Function(Duration) pump,
}) async {
  await _awaitChatScrollable(tester, pump: pump, name: 'начало ленты');
  final position = tester.state<ScrollableState>(chatListScrollable()).position;
  position.jumpTo(position.minScrollExtent);
  await pump(const Duration(milliseconds: 120));
}

/// Помощники чата без привязки к `E2e`: нужен только тестер и три действия (кадр, «успокоиться», запись в журнал). Слои симулятора
/// берут его через расширение [ChatE2e], а виджет-тест `test/integration_support/chat_driver_flow_test.dart` прогоняет те же
/// шаги на подставном сервере: ошибки помощников ловятся без симулятора.
///
/// Лента чата ленивая и после длинного ответа предыдущие пузыри уходят за край и не строятся. Поэтому «сколько ответов» и «какой
/// ответ последний» берутся из состояния `ChatCubit` (реплики и признак «идёт запрос»), а на экране проверяется только то, что
/// последний ответ показан (прокрутка к его ключу `chat-message-<id>`).
class ChatDriver {
  ChatDriver(
    this.tester, {
    required this.pump,
    required this.settle,
    this.log = _noLog,
  });

  final WidgetTester tester;
  final Future<void> Function(Duration) pump;
  final Future<void> Function() settle;
  final void Function(String) log;

  static void _noLog(String _) {}

  Finder get chatScreen => find.byKey(const Key('chat-screen'));
  Finder get chatInput => find.byKey(const Key('chat-input'));
  Finder get chatSend => find.byKey(const Key('chat-send'));
  Finder get chatRetry => find.byKey(const Key('chat-retry'));
  Finder get chatGreeting => find.byKey(const Key('chat-greeting'));
  Finder get chatLoading => find.byKey(const Key('chat-loading'));
  Finder get chatHeadlines => find.byKey(const Key('chat-headline-value'));

  /// Cubit чата ветки вкладки (экран чата должен стоять в дереве).
  ChatCubit get cubit => BlocProvider.of<ChatCubit>(tester.element(chatScreen));

  List<ChatMessage> get _messages => cubit.state.messages;

  /// Сколько ответов и ошибок в переписке (по состоянию, а не по построенным пузырям).
  int chatReplyCount() =>
      _messages.where((m) => m is ChatReply || m is ChatError).length;

  /// Сколько ответов с главной цифрой в переписке.
  int chatHeadlineCount() => _messages
      .where((m) => m is ChatReply && m.answer.headline != null)
      .length;

  /// Последний ответ или ошибка переписки.
  ChatMessage? get _lastReply {
    for (final m in _messages.reversed) {
      if (m is ChatReply || m is ChatError) return m;
    }
    return null;
  }

  /// Пузырь последнего ответа в ленте по ключу реплики; прокручивает к нему и возвращает искатель.
  Future<Finder> _revealLastReply(String where) async {
    final last = _lastReply;
    expect(last, isNotNull, reason: '$where: в переписке нет ответа');
    final message = find.byKey(ValueKey('chat-message-${last!.id}'));
    await revealInChatList(
      tester,
      message,
      name: 'последний ответ',
      pump: pump,
    );
    return message;
  }

  /// Ждёт, пока [finder] появится (по часам реального времени).
  Future<void> _waitFor(Finder finder, {int seconds = 25}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (finder.evaluate().isEmpty) {
      if (DateTime.now().isAfter(end)) {
        fail('не дождались на экране: ${finder.describeMatch(Plurality.one)}');
      }
      await pump(const Duration(milliseconds: 200));
    }
    await pump(const Duration(milliseconds: 200));
  }

  /// Состав переписки для сообщения о падении: «В» вопрос, «О» ответ, «Ош» ошибка, с номером реплики (текстов вопросов и ответов
  /// нет: в журналы они не попадают). Например `В1 О2 В3 Ош4(network)`.
  String chatTranscript() => _messages
      .map(
        (m) => switch (m) {
          ChatQuestion() => 'В${m.id}',
          ChatReply() => 'О${m.id}',
          ChatError() => 'Ош${m.id}(${m.failure.name})',
        },
      )
      .join(' ');

  /// Проверка «ровно один» с понятной причиной: шаг сценария, что искали, описание искателя, сколько нашлось и состав переписки
  /// (голое `findsOneWidget` писало только «Expected: exactly one matching candidate»).
  void _expectOne(
    Finder finder, {
    required String where,
    required String what,
  }) {
    final found = finder.evaluate().length;
    expect(
      found,
      1,
      reason:
          '$where: $what: найдено $found, нужно один; искатель: $finder; переписка: ${chatTranscript()}',
    );
  }

  /// Пузырь реплики по ключу `chat-message-<id>`: лента ленивая, текст на экране искать нельзя, реплика находится по ключу.
  Finder chatMessage(int id) => find.byKey(ValueKey('chat-message-$id'));

  /// Сколько раз в переписке задан вопрос с текстом (или подписью чипа) [text]: по состоянию, а не по экрану.
  int chatQuestionCount(String text) =>
      _messages.where((m) => m is ChatQuestion && m.text == text).length;

  /// Последняя реплика переписки — ошибка; её номер. Падает с составом переписки, если последняя реплика другая.
  ChatError _lastError(String where) {
    final last = _messages.isEmpty ? null : _messages.last;
    expect(
      last,
      isA<ChatError>(),
      reason:
          '$where: последняя реплика — ошибка; переписка: ${chatTranscript()}',
    );
    return last! as ChatError;
  }

  /// Вопрос с текстом [text] в переписке один (повтор его не дублирует) и показан в ленте один раз внутри своего пузыря.
  Future<void> expectChatQuestionShown(
    String text, {
    required String where,
  }) async {
    expect(
      chatQuestionCount(text),
      1,
      reason: '$where: вопрос в переписке один; переписка: ${chatTranscript()}',
    );
    final id = _messages
        .firstWhere((m) => m is ChatQuestion && m.text == text)
        .id;
    await revealInChatList(
      tester,
      chatMessage(id),
      name: 'вопрос (реплика $id)',
      pump: pump,
    );
    final shown = find.descendant(
      of: chatMessage(id),
      matching: find.text(text),
    );
    _expectOne(shown, where: where, what: 'текст вопроса в его пузыре');
  }

  /// Последняя реплика — ошибка [failure]: её текст показан в её пузыре один раз, «Повторить» есть в этом пузыре, если ошибку можно
  /// повторить ([ChatFailureRetry.canRetry]), и нет, если нельзя. Ошибка и кнопка ищутся по ключу пузыря, а не по тексту на экране.
  Future<void> expectChatError(
    ChatFailure failure, {
    required String where,
  }) async {
    final error = _lastError(where);
    expect(
      error.failure,
      failure,
      reason: '$where: вид ошибки; переписка: ${chatTranscript()}',
    );
    final message = chatMessage(error.id);
    await revealInChatList(
      tester,
      message,
      name: 'ошибка (реплика ${error.id})',
      pump: pump,
    );
    final text = find.descendant(
      of: message,
      matching: find.text(
        chatFailureText(failure, retryAfterSeconds: error.retryAfterSeconds),
      ),
    );
    _expectOne(text, where: where, what: 'текст ошибки в её пузыре');
    final retry = find.descendant(of: message, matching: chatRetry);
    if (failure.canRetry) {
      _expectOne(retry, where: where, what: '«Повторить» в пузыре ошибки');
    } else {
      expect(
        retry.evaluate(),
        isEmpty,
        reason:
            '$where: у этой ошибки «Повторить» нет; искатель: $retry; переписка: ${chatTranscript()}',
      );
    }
  }

  /// Нажимает «Повторить» под последней ошибкой (прокручивая к ней) и ждёт, пока ответов станет больше, чем было ошибок и ответов
  /// до нажатия. Возвращает число ответов и ошибок до нажатия.
  Future<int> chatTapRetry({required String where, bool wait = true}) async {
    final error = _lastError(where);
    final before = chatReplyCount();
    final retry = find.descendant(
      of: chatMessage(error.id),
      matching: chatRetry,
    );
    await revealInChatList(
      tester,
      retry,
      name: '«Повторить» (реплика ${error.id})',
      pump: pump,
    );
    _expectOne(retry, where: where, what: '«Повторить» в пузыре ошибки');
    await tester.tap(retry);
    await pump(const Duration(milliseconds: 200));
    // ошибка снимается сразу, ответ приходит позже: ждём ответа или новой ошибки поверх прежнего счёта
    if (wait) await waitChatReply(before: before - 1);
    return before;
  }

  /// В переписке нет ошибок и на экране нет ни одной кнопки «Повторить» (включая построенные за краем ленты).
  void expectChatNoError({required String where}) {
    expect(
      _messages.whereType<ChatError>(),
      isEmpty,
      reason: '$where: ошибок в переписке нет; переписка: ${chatTranscript()}',
    );
    expect(
      find.byKey(const Key('chat-retry'), skipOffstage: false).evaluate(),
      isEmpty,
      reason: '$where: кнопки «Повторить» нет',
    );
  }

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

  /// Ищет [target] в ленте чата и показывает его ([revealInChatList]).
  Future<void> chatReveal(Finder target, {required String name}) =>
      revealInChatList(tester, target, name: name, pump: pump);

  /// Пустой чат: заголовок, приветствие, четыре группы стартовых чипов, ни одного вопроса и ответа. Заголовки групп ищутся по
  /// ключам внутри ленты и с прокруткой до каждого (лента ленивая, на крупном шрифте группы не построены; текст «Сроки» стоит и на
  /// панели вкладок, поэтому по тексту его искать нельзя). В конце лента возвращается к началу: за проверкой идёт снимок.
  Future<void> expectChatEmpty({required String where}) async {
    expect(chatScreen, findsOneWidget, reason: '$where: экран чата');
    expect(_messages, isEmpty, reason: '$where: в переписке ничего нет');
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

  /// Открывает вкладку «ИИ» и ждёт экран чата.
  Future<void> openChatTab() async {
    await tester.tap(find.byKey(const Key('nav-ИИ')));
    await settle();
    await _waitFor(chatScreen);
  }

  /// Ждёт, пока ответов и ошибок в переписке станет больше [before] и запрос закончится (по часам реального времени). Считает
  /// состояние `ChatCubit`, а не пузыри: после длинного ответа предыдущие уходят за край ленты и не строятся.
  Future<void> waitChatReply({required int before, int seconds = 25}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (chatReplyCount() <= before || cubit.state.sending) {
      if (DateTime.now().isAfter(end)) {
        fail(
          'в чате не появился ответ или ошибка за $seconds с (реплик ${_messages.length}, ответов ${chatReplyCount()}, было $before, запрос ${cubit.state.sending ? 'идёт' : 'закончен'})',
        );
      }
      await pump(const Duration(milliseconds: 200));
    }
    await settle();
  }

  /// Ждёт, пока в переписке будет не меньше [count] ответов с главной цифрой (после «Повторить» ответ заменяет ошибку).
  Future<void> waitChatHeadlines(int count, {int seconds = 25}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (chatHeadlineCount() < count || cubit.state.sending) {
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
      log(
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
    // все чипы с этой подписью в ленте; нажимается последний (продолжение под последним ответом новее стартового чипа)
    final chips = find.descendant(
      of: chatScreen,
      matching: find.widgetWithText(InkWell, label),
    );
    await chatReveal(chips, name: 'чип «$label»');
    final chip = chips.last;
    await tester.ensureVisible(chip);
    await pump(const Duration(milliseconds: 200));
    await tester.tap(chip);
    await pump(const Duration(milliseconds: 200));
    if (wait) await waitChatReply(before: before);
    return before;
  }

  /// Главная цифра последнего ответа (текст как есть), показанная в ленте.
  Future<String> chatLastHeadline({String where = 'чат'}) async {
    final message = await _revealLastReply(where);
    final headline = find.descendant(of: message, matching: chatHeadlines);
    _expectOne(headline, where: where, what: 'главная цифра последнего ответа');
    await chatReveal(headline, name: 'главная цифра ответа');
    return tester.widget<Text>(headline).data!;
  }

  /// Ответ «Сколько на счетах»: подпись и цифра остатка равны расчёту по генератору.
  Future<void> expectChatBalanceAnswer(
    ChatReference ref, {
    required String where,
  }) async {
    expect(
      await chatLastHeadline(where: where),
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
      await chatLastHeadline(where: where),
      chatRubles(ref.receivablesKopecks),
      reason: '$where: общий долг в ответе равен расчёту по демо-данным',
    );
    await expectChatDataLine(ref, where: where);
  }

  /// «Данные на …» с датой последнего снимка и плашка над ответом по правилу трёх суток (у последнего ответа).
  Future<void> expectChatDataLine(
    ChatReference ref, {
    required String where,
  }) async {
    final message = await _revealLastReply(where);
    final line = find.descendant(
      of: message,
      matching: find.byKey(const Key('chat-data-line')),
    );
    _expectOne(
      line,
      where: where,
      what: 'строка «Данные на …» последнего ответа',
    );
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
    final plate = find.descendant(
      of: message,
      matching: find.text(chatStaleText(text)),
    );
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

/// Помощники чата для слоёв симулятора: тонкая обёртка над [ChatDriver] (вся логика там, её же гоняет виджет-тест).
extension ChatE2e on E2e {
  ChatDriver get chat =>
      ChatDriver(tester, pump: pump, settle: settle, log: progress);

  Finder get chatScreen => chat.chatScreen;
  Finder get chatInput => chat.chatInput;
  Finder get chatSend => chat.chatSend;
  Finder get chatRetry => chat.chatRetry;
  Finder get chatGreeting => chat.chatGreeting;
  Finder get chatLoading => chat.chatLoading;
  Finder get chatHeadlines => chat.chatHeadlines;

  void expectChatNotClipped(double width) => chat.expectChatNotClipped(width);
  int chatReplyCount() => chat.chatReplyCount();
  int chatHeadlineCount() => chat.chatHeadlineCount();
  Future<void> openChatTab() => chat.openChatTab();
  Future<void> chatReveal(Finder target, {required String name}) =>
      chat.chatReveal(target, name: name);
  Future<void> expectChatEmpty({required String where}) =>
      chat.expectChatEmpty(where: where);
  Future<void> waitChatReply({required int before, int seconds = 25}) =>
      chat.waitChatReply(before: before, seconds: seconds);
  Future<void> waitChatHeadlines(int count, {int seconds = 25}) =>
      chat.waitChatHeadlines(count, seconds: seconds);
  Future<void> chatUnfocus() => chat.chatUnfocus();
  Future<int> chatAsk(String question, {bool wait = true}) =>
      chat.chatAsk(question, wait: wait);
  Future<int> chatTapChip(String label, {bool wait = true}) =>
      chat.chatTapChip(label, wait: wait);
  Future<String> chatLastHeadline({String where = 'чат'}) =>
      chat.chatLastHeadline(where: where);
  Finder chatMessage(int id) => chat.chatMessage(id);
  int chatQuestionCount(String text) => chat.chatQuestionCount(text);
  String chatTranscript() => chat.chatTranscript();
  Future<void> expectChatQuestionShown(String text, {required String where}) =>
      chat.expectChatQuestionShown(text, where: where);
  Future<void> expectChatError(ChatFailure failure, {required String where}) =>
      chat.expectChatError(failure, where: where);
  Future<int> chatTapRetry({required String where, bool wait = true}) =>
      chat.chatTapRetry(where: where, wait: wait);
  void expectChatNoError({required String where}) =>
      chat.expectChatNoError(where: where);
  Future<void> expectChatBalanceAnswer(
    ChatReference ref, {
    required String where,
  }) => chat.expectChatBalanceAnswer(ref, where: where);
  Future<void> expectChatReceivablesAnswer(
    ChatReference ref, {
    required String where,
  }) => chat.expectChatReceivablesAnswer(ref, where: where);
  Future<void> expectChatDataLine(ChatReference ref, {required String where}) =>
      chat.expectChatDataLine(ref, where: where);
  List<String> chatReadingOrder() => chat.chatReadingOrder();
  void expectChatReadingOrder({
    required String question,
    required String where,
  }) => chat.expectChatReadingOrder(question: question, where: where);
  void expectChatTargets({required String where}) =>
      chat.expectChatTargets(where: where);
}
