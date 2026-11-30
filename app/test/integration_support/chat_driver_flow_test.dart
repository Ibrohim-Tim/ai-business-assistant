import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/chat/bloc/chat_state.dart' show ChatFailure;
import 'package:app/features/chat/data/chat_models.dart';
import 'package:app/features/chat/ui/chat_bubbles.dart' show ChatAnswerBubble;
import 'package:app/features/chat/ui/chat_screen.dart' show chatStaleText;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/support/chat_e2e.dart';
import '../../integration_test/support/chat_group_contrast.dart';
import '../features/chat/ui/chat_edge_test.dart' show pumpChatTab;
import '../support/chat_fixture.dart';
import '../support/roboto.dart';

// Помощники слоёв симулятора для чата (`ChatDriver`, integration_test/support/chat_e2e.dart) на тех же шагах, что идут на симуляторе,
// но на подставном сервере: вопрос чипом, затем набором с клавиатуры и ещё один набором, лента длиннее экрана (длинный ответ про долги
// выталкивает прежние пузыри за край), масштабы 1.0, 2.0 и 3.12, ширина 402, обе темы. Слои 1, 2, 5 падали на таких шагах из-за
// помощников (счёт построенных пузырей, `.last` у пустого искателя, число узлов семантики против построенных заголовков), а не из-за
// приложения; здесь такие ошибки ловятся без симулятора. Что тест не доказывает: реальный сервер, шрифт SF и клавиатуру iOS.

const double _maxScale = 3.1176;

final _asOf = CalendarDate(2026, 9, 29);
const int _balanceKopecks = 41230000;
const int _receivablesKopecks = 180000000;

ChatAnswer _balance() =>
    okAnswer(value: chatRubles(_balanceKopecks))
        .copyWithStale(true, 'Данные на ${formatLongDate(_asOf)}');

extension on ChatAnswer {
  ChatAnswer copyWithStale(bool stale, String dataLine) => ChatAnswer(
    status: status,
    intent: intent,
    title: title,
    headline: headline,
    notes: notes,
    items: items,
    asOf: '2026-09-29',
    dataLine: dataLine,
    stale: stale,
    suggestions: suggestions,
  );
}

/// Длинный ответ про долги: заметно выше экрана на крупном шрифте.
ChatAnswer _receivables() => ChatAnswer(
  status: ChatStatus.ok,
  intent: 'receivables_total',
  title: 'Показываю: кто нам должен',
  headline: ChatHeadline(
    label: 'Нам должны',
    value: chatRubles(_receivablesKopecks),
  ),
  notes: const ['Должников: 6.', 'Из них просрочено: 9 200 ₽.'],
  items: [
    for (var i = 1; i <= 5; i++)
      ChatItem(
        name: 'ООО «Контрагент $i»',
        detail: 'просрочено на ${60 + i} дней',
        amount: chatRubles(i * 10000000),
      ),
  ],
  asOf: '2026-09-29',
  dataLine: 'Данные на ${formatLongDate(_asOf)}',
  stale: true,
  suggestions: const [
    ChatChip(label: 'Кто просрочил платёж?', intent: 'receivables_overdue'),
  ],
);

ChatAnswer _byQuestion(String asked) =>
    asked.toLowerCase().contains('должен') ? _receivables() : _balance();

ChatFixture _server() {
  final f = ChatFixture();
  f.respond(_byQuestion);
  return f;
}

ChatReference get _ref => ChatReference(
  balanceKopecks: _balanceKopecks,
  receivablesKopecks: _receivablesKopecks,
  asOf: _asOf,
);

ChatDriver _driver(WidgetTester tester) => ChatDriver(
  tester,
  pump: (d) => tester.pump(d),
  settle: () => tester.pumpAndSettle(),
);

void main() {
  setUpAll(loadRoboto);

  for (final brightness in Brightness.values) {
    for (final scale in const [1.0, 2.0, _maxScale]) {
      testWidgets(
        'шаги слоёв 1 и 5: пустой чат, чип, вопрос набором, ещё вопрос набором; ${brightness.name}, масштаб $scale, ширина 402',
        (tester) async {
          final handle = tester.ensureSemantics();
          final server = _server();
          await pumpChatTab(tester, brightness, scale: scale, chat: server);
          final d = _driver(tester);
          const w = 402.0;

          // пустой чат: четыре группы находятся по ключам с прокруткой (на максимуме лента ленивая), подсказка поля цела
          await d.expectChatEmpty(where: 'пустой, масштаб $scale');
          d.expectChatNotClipped(w);
          // слой 5: заголовки групп (в ленте и в запасе кэша за краем) считаются расчётом, узлы и построенные заголовки согласованы
          final empty = checkChatGroupContrast(
            tester,
            atLeast: scale == 1.0 ? 4 : 0,
          );
          expect(
            empty.problems,
            isEmpty,
            reason: 'заголовки групп, пустой чат',
          );

          // вопрос чипом (на максимуме чип «Сколько на счетах?» не построен: ищется прокруткой)
          final beforeChip = await d.chatTapChip(chatChipBalance);
          expect(beforeChip, 0);
          expect(d.chatReplyCount(), 1);
          await d.expectChatBalanceAnswer(_ref, where: 'чип, масштаб $scale');
          d.expectChatNotClipped(w);
          expect(
            checkChatGroupContrast(tester).problems,
            isEmpty,
            reason: 'заголовков групп после ответа нет',
          );

          // вопрос набором: длинный ответ выталкивает прежний за край ленты, но ответ засчитывается по состоянию
          final beforeTyped = await d.chatAsk(chatTypedReceivables);
          expect(beforeTyped, 1);
          expect(d.chatReplyCount(), 2);
          await d.expectChatReceivablesAnswer(
            _ref,
            where: 'набором, масштаб $scale',
          );
          d.expectChatNotClipped(w);

          // и ещё вопрос набором (как второй заход слоя 1)
          await d.chatAsk(chatTypedBalance);
          expect(d.chatReplyCount(), 3);
          expect(d.chatHeadlineCount(), 3);
          await d.expectChatBalanceAnswer(
            _ref,
            where: 'второй вопрос набором, масштаб $scale',
          );
          d.expectChatNotClipped(w);
          // порядок чтения слой 5 проверяет на 1.0 и 2.0; на максимуме вопрос выше экрана и узел скрыт (VoiceOver его не читает)
          if (scale <= 2.0) {
            d.expectChatReadingOrder(
              question: chatTypedBalance,
              where: 'масштаб $scale',
            );
          }
          d.expectChatTargets(where: 'масштаб $scale');
          await d.waitChatHeadlines(3);
          expect(server.asked, [
            chatChipBalance,
            chatTypedReceivables,
            chatTypedBalance,
          ]);
          expect(tester.takeException(), isNull);
          handle.dispose();
        },
      );
    }
  }

  // Слой 2, E13: обрыв связи посреди переписки и «Повторить». Данные устаревшие (плашка и «Данные на …» в каждом ответе), в ленте два
  // ответа и вопрос между ними, лента длиннее экрана. Слой падал на `find.text(вопрос) findsOneWidget`: текст вопроса не найден,
  // потому что вопрос выше экрана (лента ленивая, после длинного ответа он за краем).
  for (final brightness in Brightness.values) {
    for (final scale in const [1.0, 2.0]) {
      testWidgets(
        'шаги слоя 2, E13: чип, сервер остановлен, вопрос и ошибка, сервер вернулся, «Повторить»; устаревшие данные; ${brightness.name}, масштаб $scale',
        (tester) async {
          final handle = tester.ensureSemantics();
          final server = _server();
          await pumpChatTab(tester, brightness, scale: scale, chat: server);
          final d = _driver(tester);

          await d.openChatTab();
          await d.chatTapChip(chatChipBalance);
          expect(d.chatHeadlineCount(), 1);
          await d.chatLastHeadline(where: 'E13: первый ответ');
          // данные устаревшие: у ответа плашка и строка «Данные на …»
          expect(
            find.text(chatStaleText('Данные на ${formatLongDate(_asOf)}')),
            findsWidgets,
          );

          // связь оборвалась
          server.throws(const ApiNetworkError());
          final before = await d.chatAsk(chatTypedReceivables);
          expect(before, 1);
          await d.expectChatError(
            ChatFailure.network,
            where: 'E13: под вопросом ошибка сети',
          );
          expect(d.chatHeadlineCount(), 1, reason: 'прежний ответ остался');

          // связь вернулась, «Повторить» отправляет тот же вопрос
          server.respond(_byQuestion);
          await d.chatTapRetry(where: 'E13: «Повторить»');
          await d.waitChatHeadlines(2);
          d.expectChatNoError(where: 'E13: после удачного повтора');
          await d.expectChatQuestionShown(
            chatTypedReceivables,
            where: 'E13: повтор не дублирует вопрос',
          );
          expect(d.chatReplyCount(), 2);
          expect(server.asked, [
            chatChipBalance,
            chatTypedReceivables,
            chatTypedReceivables,
          ], reason: 'повтор отправил тот же вопрос');
          final position = tester
              .state<ScrollableState>(chatListScrollable())
              .position;
          expect(
            position.maxScrollExtent,
            greaterThan(0),
            reason: 'лента длиннее экрана',
          );
          expect(tester.takeException(), isNull);
          handle.dispose();
        },
      );
    }
  }

  for (final scale in const [1.0, 2.0]) {
    testWidgets(
      'E13: найденная причина (масштаб $scale): текст вопроса по `find.text` после повтора не находится ровно один раз (вопрос за краем ленты), по ключу реплики находится',
      (tester) async {
        final server = _server();
        await pumpChatTab(tester, Brightness.light, scale: 2.0, chat: server);
        final d = _driver(tester);
        await d.chatTapChip(chatChipBalance);
        server.throws(const ApiNetworkError());
        await d.chatAsk(chatTypedReceivables);
        server.respond(_byQuestion);
        await d.chatTapRetry(where: 'E13');
        await d.waitChatHeadlines(2);
        // прежняя проверка слоя: вопрос после длинного ответа уже не на экране
        expect(
          find.text(chatTypedReceivables).evaluate().length,
          isNot(1),
          reason: 'вопрос выше экрана: поиск по тексту его не видит',
        );
        await d.expectChatQuestionShown(chatTypedReceivables, where: 'E13');
        expect(find.text(chatTypedReceivables).evaluate().length, 1);
      },
    );
  }

  // Слой 2, E16: лимит 429 (без «Повторить»), после сброса лимита вопрос проходит; данные устаревшие, лента длиннее экрана.
  for (final scale in const [1.0, 2.0]) {
    testWidgets(
      'шаги слоя 2, E16: лимит 429 и ответ после сброса; масштаб $scale',
      (tester) async {
        final server = _server();
        await pumpChatTab(tester, Brightness.light, scale: scale, chat: server);
        final d = _driver(tester);
        await d.chatTapChip(chatChipBalance);
        server.throws(const ApiRateLimited());
        await d.chatAsk(chatTypedBalance);
        await d.expectChatError(
          ChatFailure.rateLimited,
          where: 'E16: сообщение о лимите без «Повторить»',
        );
        server.respond(_byQuestion);
        await d.chatAsk(chatTypedReceivables);
        expect(d.chatHeadlineCount(), 2);
        await d.chatLastHeadline(where: 'E16: ответ после сброса лимита');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'сообщение о падении проверки называет шаг, искатель и состав переписки',
    (tester) async {
      final server = _server();
      await pumpChatTab(tester, Brightness.light, chat: server);
      final d = _driver(tester);
      await d.chatTapChip(chatChipBalance);
      Object? error;
      try {
        // ошибки в переписке нет: проверка называет, что ждали и что нашлось
        await d.expectChatError(ChatFailure.network, where: 'ШАГ-ПРОВЕРКИ');
      } on TestFailure catch (e) {
        error = e;
      }
      final message = (error! as TestFailure).message!;
      expect(message, contains('ШАГ-ПРОВЕРКИ'));
      expect(message, contains('В1 О2'));
      Object? second;
      try {
        await d.expectChatQuestionShown('нет такого вопроса', where: 'ШАГ-2');
      } on TestFailure catch (e) {
        second = e;
      }
      expect((second! as TestFailure).message, contains('ШАГ-2'));
    },
  );

  testWidgets(
    'на максимальном шрифте после длинного ответа построены не все пузыри (сценарий действительно проверяет ленивую ленту)',
    (tester) async {
      final server = _server();
      await pumpChatTab(
        tester,
        Brightness.light,
        scale: _maxScale,
        chat: server,
      );
      final d = _driver(tester);
      await d.chatTapChip(chatChipBalance);
      await d.chatAsk(chatTypedReceivables);
      await d.chatAsk(chatTypedBalance);
      expect(d.chatReplyCount(), 3);
      expect(
        find.byType(ChatAnswerBubble).evaluate().length,
        lessThan(3),
        reason: 'часть ответов за краем ленты не построена',
      );
    },
  );

  testWidgets('вопрос без ответа: ожидание падает с понятным сообщением', (
    tester,
  ) async {
    final server = ChatFixture();
    server.respond((_) => _balance());
    await pumpChatTab(tester, Brightness.light, chat: server);
    final d = _driver(tester);
    Object? error;
    try {
      await d.waitChatReply(before: 0, seconds: 1);
    } on TestFailure catch (e) {
      error = e;
    }
    expect(error, isA<TestFailure>());
    expect(
      (error! as TestFailure).message,
      contains('не появился ответ или ошибка'),
    );
  });

  testWidgets('пока ленты чата нет, прокрутка ждёт и падает понятно, а не '
      'Bad state', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox())),
    );
    Object? error;
    try {
      await revealInChatList(
        tester,
        find.byKey(const Key('нет такого')),
        name: 'чего-то',
        pump: (d) => tester.pump(d),
      );
    } on TestFailure catch (e) {
      error = e;
    }
    expect(error, isA<TestFailure>());
    expect((error! as TestFailure).message, contains('ленты чата нет'));
  });
}
