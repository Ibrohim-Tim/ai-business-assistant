import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/chat/data/chat_models.dart';
import 'package:app/features/chat/ui/chat_bubbles.dart' show ChatAnswerBubble;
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

ChatFixture _server() {
  final f = ChatFixture();
  f.respond(
    (asked) =>
        asked.toLowerCase().contains('должен') ? _receivables() : _balance(),
  );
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
