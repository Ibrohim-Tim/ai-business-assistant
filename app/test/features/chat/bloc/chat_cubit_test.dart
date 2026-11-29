import 'dart:async';

import 'package:app/core/network/api_error.dart';
import 'package:app/features/chat/bloc/chat_cubit.dart';
import 'package:app/features/chat/bloc/chat_state.dart';
import 'package:app/features/chat/data/chat_api.dart';
import 'package:app/features/chat/data/chat_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/chat_fixture.dart';

// Состояния ChatCubit: реплики и черновик в памяти, один запрос за раз, лимит реплик, повтор, закрытие доступа и закрытие Cubit.

ChatCubit make(ChatFixture f) {
  final cubit = ChatCubit(api: f.api);
  addTearDown(cubit.close);
  return cubit;
}

List<Type> kinds(ChatCubit c) => [
  for (final m in c.state.messages) m.runtimeType,
];

void main() {
  group('вопрос', () {
    test('начальное состояние: пусто, не идёт запрос, черновик пуст', () {
      final c = make(ChatFixture());
      expect(c.state.messages, isEmpty);
      expect(c.state.sending, isFalse);
      expect(c.state.draft, '');
      expect(c.state.isEmpty, isTrue);
    });

    test('ответ: вопрос и ответ в ленте, запрос шёл и закончился', () async {
      final f = ChatFixture();
      final c = make(f);
      final states = <ChatState>[];
      c.stream.listen(states.add);
      expect(c.sendQuestion('  Сколько на счетах?  '), isTrue);
      await pumpEventQueue();
      expect(kinds(c), [ChatQuestion, ChatReply]);
      final q = c.state.messages[0] as ChatQuestion;
      final r = c.state.messages[1] as ChatReply;
      expect(
        q.text,
        'Сколько на счетах?',
        reason: 'пробелы по краям обрезаются',
      );
      expect(q.chip, isNull);
      expect(r.questionId, q.id);
      expect(r.answer.headline!.label, 'Остаток на счетах');
      expect(c.state.sending, isFalse);
      expect(states.map((s) => s.sending), [true, false]);
      expect(f.asked, ['Сколько на счетах?']);
    });

    test(
      'черновик очищается, когда вопрос принят, и остаётся, когда нет',
      () async {
        final c = make(ChatFixture());
        c.setDraft('Сколько на счетах?');
        expect(c.state.draft, 'Сколько на счетах?');
        c.sendQuestion('Сколько на счетах?');
        expect(c.state.draft, '');
        c.setDraft('второй вопрос');
        expect(c.sendQuestion('второй вопрос'), isFalse, reason: 'идёт запрос');
        expect(c.state.draft, 'второй вопрос');
        await pumpEventQueue();
        expect(c.sendQuestion('второй вопрос'), isTrue);
        expect(c.state.draft, '');
      },
    );

    test('черновик чип не трогает', () async {
      final c = make(ChatFixture());
      c.setDraft('недописанное');
      c.sendChip(
        const ChatChip(label: 'Сколько на счетах?', intent: 'balance_now'),
      );
      expect(c.state.draft, 'недописанное');
    });

    test('пустой вопрос и вопрос из пробелов не отправляются', () async {
      final f = ChatFixture();
      final c = make(f);
      for (final q in ['', '   ', '\n\t ']) {
        expect(c.sendQuestion(q), isFalse, reason: 'вопрос «$q»');
      }
      await pumpEventQueue();
      expect(c.state.messages, isEmpty);
      expect(f.asked, isEmpty);
    });

    test('предел вопроса: 300 знаков можно, 301 нельзя; считаются знаки, а не байты', () async {
      final f = ChatFixture();
      final c = make(f);
      expect(c.sendQuestion('р' * 301), isFalse);
      expect(c.state.messages, isEmpty);
      expect(
        c.sendQuestion('р' * 300),
        isTrue,
        reason: 'кириллица в два байта: 600 байт, но 300 знаков',
      );
      await pumpEventQueue();
      expect(f.asked.single.runes.length, 300);
    });

    test('чип: подпись становится вопросом, чип уходит как есть', () async {
      final f = ChatFixture();
      final c = make(f);
      const chip = ChatChip(
        label: 'Расходы за прошлый месяц',
        intent: 'expenses_total',
        period: 'last_month',
      );
      expect(c.sendChip(chip), isTrue);
      await pumpEventQueue();
      final q = c.state.messages.first as ChatQuestion;
      expect(q.text, 'Расходы за прошлый месяц');
      expect(q.chip, chip);
      expect(verify(() => f.api.askChip(chip)).callCount, 1);
      verifyNever(() => f.api.askQuestion(any()));
    });

    test(
      'ответ с незнакомым статусом попадает в ленту как безопасный',
      () async {
        final f = ChatFixture()
          ..returns(ChatAnswer.fromJson({'status': 'новый'}));
        final c = make(f);
        c.sendQuestion('расходы');
        await pumpEventQueue();
        final r = c.state.messages.last as ChatReply;
        expect(r.answer.status, ChatStatus.failed);
        expect(r.answer.suggestions, isNotEmpty);
      },
    );
  });

  group('один запрос за раз', () {
    test(
      'вторая отправка во время запроса игнорируется, запрос один',
      () async {
        final f = ChatFixture();
        final gate = Completer<ChatAnswer>();
        when(() => f.api.askQuestion(any())).thenAnswer((_) => gate.future);
        final c = make(f);
        expect(c.sendQuestion('первый'), isTrue);
        expect(c.state.sending, isTrue);
        expect(c.sendQuestion('второй'), isFalse);
        expect(
          c.sendChip(const ChatChip(label: 'Чип', intent: 'balance_now')),
          isFalse,
        );
        expect(
          c.state.messages,
          hasLength(1),
          reason: 'второго вопроса в ленте нет',
        );
        verify(() => f.api.askQuestion(any())).called(1);
        verifyNever(() => f.api.askChip(any()));
        gate.complete(okAnswer());
        await pumpEventQueue();
        expect(c.state.sending, isFalse);
        expect(kinds(c), [ChatQuestion, ChatReply]);
        // после ответа новый вопрос принимается
        expect(c.sendQuestion('третий'), isTrue);
      },
    );

    test('двадцать отправок подряд за один кадр: принята одна', () async {
      final f = ChatFixture();
      final gate = Completer<ChatAnswer>();
      when(() => f.api.askQuestion(any())).thenAnswer((_) => gate.future);
      final c = make(f);
      final accepted = [
        for (var i = 0; i < 20; i++) c.sendQuestion('вопрос $i'),
      ];
      expect(accepted.where((a) => a), hasLength(1));
      gate.complete(okAnswer());
      await pumpEventQueue();
      expect(c.state.messages, hasLength(2));
    });

    test('повтор во время запроса игнорируется', () async {
      final f = ChatFixture()..throws(const ApiNetworkError());
      final c = make(f);
      c.sendQuestion('расходы');
      await pumpEventQueue();
      final error = c.state.messages.last as ChatError;
      final gate = Completer<ChatAnswer>();
      when(() => f.api.askQuestion(any())).thenAnswer((_) => gate.future);
      expect(c.retry(error.id), isTrue);
      expect(c.retry(error.id), isFalse, reason: 'запрос уже идёт');
      expect(c.sendQuestion('другой'), isFalse);
      gate.complete(okAnswer());
      await pumpEventQueue();
    });
  });

  group('ошибки и повтор для этого же вопроса', () {
    final cases = <String, (Object, ChatFailure, bool)>{
      'нет связи': (const ApiNetworkError(), ChatFailure.network, true),
      'таймаут': (const ApiTimeout(), ChatFailure.timeout, true),
      '500': (const ApiServerError(500), ChatFailure.server, true),
      '503 без подписки': (const ApiServerError(503), ChatFailure.server, true),
      'непонятный ответ': (const ApiBadResponse(), ChatFailure.server, true),
      'перенаправление': (const ApiRedirect(302), ChatFailure.server, true),
      '429': (
        const ApiRateLimited(retryAfterSeconds: 1800),
        ChatFailure.rateLimited,
        false,
      ),
      '400': (const ApiRejected(400), ChatFailure.rejected, false),
      '404': (const ApiRejected(404), ChatFailure.rejected, false),
      'неизвестное исключение': (StateError('сбой'), ChatFailure.server, true),
    };
    for (final entry in cases.entries) {
      test(
        '${entry.key}: ошибка под вопросом, повтор ${entry.value.$3 ? 'есть' : 'запрещён'}',
        () async {
          final f = ChatFixture()..throws(entry.value.$1);
          final c = make(f);
          c.sendQuestion('Сколько на счетах?');
          await pumpEventQueue();
          expect(kinds(c), [ChatQuestion, ChatError]);
          final q = c.state.messages[0] as ChatQuestion;
          final e = c.state.messages[1] as ChatError;
          expect(e.failure, entry.value.$2);
          expect(e.questionId, q.id);
          expect(e.failure.canRetry, entry.value.$3);
          expect(c.state.sending, isFalse);
          expect(c.retry(e.id), entry.value.$3);
          await pumpEventQueue();
          expect(
            f.asked.length,
            entry.value.$3 ? 2 : 1,
            reason:
                'повтор отправляет тот же вопрос ещё раз, а запрещённый нет',
          );
        },
      );
    }

    test('429: Retry-After сохраняется в ошибке', () async {
      final f = ChatFixture()
        ..throws(const ApiRateLimited(retryAfterSeconds: 1800));
      final c = make(f);
      c.sendQuestion('расходы');
      await pumpEventQueue();
      expect((c.state.messages.last as ChatError).retryAfterSeconds, 1800);
      final g = ChatFixture()..throws(const ApiRateLimited());
      final d = make(g);
      d.sendQuestion('расходы');
      await pumpEventQueue();
      expect((d.state.messages.last as ChatError).retryAfterSeconds, isNull);
    });

    test('повтор успешный: вопрос остался один, ошибка заменена ответом на этот же вопрос', () async {
      final f = ChatFixture()..throws(const ApiServerError(500));
      final c = make(f);
      c.sendQuestion('Сколько на счетах?');
      await pumpEventQueue();
      final q = c.state.messages[0] as ChatQuestion;
      final e = c.state.messages[1] as ChatError;
      f.returns(okAnswer());
      expect(c.retry(e.id), isTrue);
      expect(c.state.sending, isTrue);
      expect(kinds(c), [ChatQuestion], reason: 'ошибка снята на время повтора');
      await pumpEventQueue();
      expect(kinds(c), [ChatQuestion, ChatReply]);
      expect((c.state.messages[1] as ChatReply).questionId, q.id);
      expect(f.asked, ['Сколько на счетах?', 'Сколько на счетах?']);
      expect(c.state.sending, isFalse);
    });

    test('повтор снова с ошибкой: опять одна ошибка под вопросом', () async {
      final f = ChatFixture()..throws(const ApiNetworkError());
      final c = make(f);
      c.sendQuestion('расходы');
      await pumpEventQueue();
      c.retry((c.state.messages.last as ChatError).id);
      await pumpEventQueue();
      expect(kinds(c), [ChatQuestion, ChatError]);
    });

    test('повтор чипа отправляет тот же чип', () async {
      final f = ChatFixture()..throws(const ApiNetworkError());
      final c = make(f);
      const chip = ChatChip(
        label: 'Кто мне должен?',
        intent: 'receivables_total',
      );
      c.sendChip(chip);
      await pumpEventQueue();
      f.returns(okAnswer());
      c.retry((c.state.messages.last as ChatError).id);
      await pumpEventQueue();
      verify(() => f.api.askChip(chip)).called(2);
    });

    test(
      'повторить можно только последнюю ошибку и только по её номеру',
      () async {
        final f = ChatFixture()..throws(const ApiNetworkError());
        final c = make(f);
        c.sendQuestion('первый');
        await pumpEventQueue();
        final first = c.state.messages.last as ChatError;
        c.sendQuestion('второй');
        await pumpEventQueue();
        final second = c.state.messages.last as ChatError;
        f.returns(okAnswer());
        expect(
          c.retry(first.id),
          isFalse,
          reason: 'после неё разговор пошёл дальше',
        );
        expect(c.retry(9999), isFalse);
        expect(
          c.retry(first.id + 1),
          isFalse,
          reason: 'это вопрос, а не ошибка',
        );
        expect(c.retry(second.id), isTrue);
        await pumpEventQueue();
      },
    );

    test(
      'повтор без ошибки в ленте и в пустом чате ничего не делает',
      () async {
        final f = ChatFixture();
        final c = make(f);
        expect(c.retry(1), isFalse);
        c.sendQuestion('расходы');
        await pumpEventQueue();
        expect(
          c.retry(c.state.messages.last.id),
          isFalse,
          reason: 'последняя реплика — ответ',
        );
      },
    );
  });

  group('закрытие доступа: 401, 403 подписки, 503 подписки', () {
    for (final error in const <ApiAccessClosed>[
      ApiUnauthorized(),
      ApiSubscriptionInactive(),
      ApiSubscriptionUnavailable(),
    ]) {
      test(
        '$error: ошибка не рисуется, запрос закончен, вопрос остаётся',
        () async {
          final f = ChatFixture()..throws(error);
          final c = make(f);
          c.sendQuestion('расходы');
          await pumpEventQueue();
          expect(kinds(c), [
            ChatQuestion,
          ], reason: 'экран уходит сам, ошибки в ленте нет');
          expect(c.state.sending, isFalse);
        },
      );

      test('$error при повторе так же без ошибки', () async {
        final f = ChatFixture()..throws(const ApiServerError(500));
        final c = make(f);
        c.sendQuestion('расходы');
        await pumpEventQueue();
        final e = c.state.messages.last as ChatError;
        f.throws(error);
        c.retry(e.id);
        await pumpEventQueue();
        expect(kinds(c), [ChatQuestion]);
        expect(c.state.sending, isFalse);
      });
    }
  });

  group('не больше 20 реплик', () {
    test('в ленте последние 20, лента начинается с вопроса', () async {
      final f = ChatFixture();
      final c = make(f);
      for (var i = 1; i <= 15; i++) {
        c.sendQuestion('вопрос $i');
        await pumpEventQueue();
        expect(
          c.state.messages.length,
          lessThanOrEqualTo(chatMaxMessages),
          reason: 'после вопроса $i',
        );
        expect(
          c.state.messages.first,
          isA<ChatQuestion>(),
          reason: 'после вопроса $i',
        );
      }
      expect(c.state.messages, hasLength(20));
      final texts = [
        for (final m in c.state.messages.whereType<ChatQuestion>()) m.text,
      ];
      expect(texts.first, 'вопрос 6');
      expect(texts.last, 'вопрос 15');
      expect(texts, hasLength(10));
    });

    test(
      'ровно 20 реплик ещё не обрезаются, двадцать первая обрезает пару',
      () async {
        final c = make(ChatFixture());
        for (var i = 1; i <= 10; i++) {
          c.sendQuestion('вопрос $i');
          await pumpEventQueue();
        }
        expect(c.state.messages, hasLength(20));
        expect((c.state.messages.first as ChatQuestion).text, 'вопрос 1');
        c.sendQuestion('вопрос 11');
        // пара «вопрос 1 и ответ на него» ушла целиком, вопрос 11 добавился: 19 реплик, лента начинается с вопроса
        expect(c.state.messages, hasLength(19));
        expect(
          c.state.messages.first,
          isA<ChatQuestion>(),
          reason: 'ответ без своего вопроса не остаётся первым',
        );
        expect((c.state.messages.first as ChatQuestion).text, 'вопрос 2');
        await pumpEventQueue();
        expect(c.state.messages, hasLength(20));
        expect((c.state.messages.first as ChatQuestion).text, 'вопрос 2');
      },
    );

    test('ответ на обрезанный вопрос не остаётся в ленте сиротой', () async {
      final c = make(ChatFixture());
      for (var i = 1; i <= 10; i++) {
        c.sendQuestion('вопрос $i');
        await pumpEventQueue();
      }
      c.sendQuestion('вопрос 11');
      final ids = {
        for (final m in c.state.messages.whereType<ChatQuestion>()) m.id,
      };
      for (final m in c.state.messages.whereType<ChatReply>()) {
        expect(
          ids,
          contains(m.questionId),
          reason: 'ответ на вопрос, которого в ленте нет',
        );
      }
      await pumpEventQueue();
    });
  });

  group('черновик', () {
    test('хранится в состоянии; тот же текст состояния не выпускает', () async {
      final c = make(ChatFixture());
      final states = <ChatState>[];
      c.stream.listen(states.add);
      c.setDraft('сколько');
      c.setDraft('сколько');
      c.setDraft('сколько на счетах');
      await pumpEventQueue();
      expect(c.state.draft, 'сколько на счетах');
      expect(states, hasLength(2));
    });
  });

  group('закрытие Cubit', () {
    test('после close запросы не начинаются, состояний нет', () async {
      final f = ChatFixture();
      final c = ChatCubit(api: f.api);
      c.sendQuestion('расходы');
      await pumpEventQueue();
      await c.close();
      final before = f.asked.length;
      expect(c.sendQuestion('ещё'), isFalse);
      expect(
        c.sendChip(const ChatChip(label: 'x', intent: 'balance_now')),
        isFalse,
      );
      expect(c.retry(1), isFalse);
      expect(() => c.setDraft('текст'), returnsNormally);
      expect(f.asked.length, before);
    });

    test(
      'close во время запроса: ответ пришёл позже — ничего не падает',
      () async {
        final f = ChatFixture();
        final gate = Completer<ChatAnswer>();
        when(() => f.api.askQuestion(any())).thenAnswer((_) => gate.future);
        final c = ChatCubit(api: f.api);
        c.sendQuestion('расходы');
        await c.close();
        gate.complete(okAnswer());
        await pumpEventQueue();
        expect(c.isClosed, isTrue);
      },
    );

    test(
      'close во время запроса: ошибка пришла позже — ничего не падает',
      () async {
        final f = ChatFixture();
        final gate = Completer<ChatAnswer>();
        when(() => f.api.askQuestion(any())).thenAnswer((_) => gate.future);
        final c = ChatCubit(api: f.api);
        c.sendQuestion('расходы');
        await c.close();
        gate.completeError(const ApiNetworkError());
        await pumpEventQueue();
        expect(c.isClosed, isTrue);
      },
    );
  });

  group('текст вопросов не утекает', () {
    test('toString состояния и реплик без текста вопроса и ответа', () async {
      final f = ChatFixture();
      final c = make(f);
      c.sendQuestion('секретный-вопрос-123');
      await pumpEventQueue();
      c.setDraft('секретный-черновик-456');
      final text = [
        c.state.toString(),
        ...c.state.messages.map((m) => m.toString()),
      ].join('\n');
      expect(text, isNot(contains('секретный')));
      expect(text, isNot(contains('412')));
    });

    test('ошибка не содержит текста вопроса', () async {
      final f = ChatFixture()..throws(const ApiServerError(500));
      final c = make(f);
      c.sendQuestion('секретный-вопрос-123');
      await pumpEventQueue();
      final e = c.state.messages.last as ChatError;
      expect(e.toString(), isNot(contains('секретный')));
      expect(e.failure.toString(), isNot(contains('секретный')));
    });
  });

  test(
    'чип с длинной подписью отправляется: предел только у набранного текста',
    () async {
      final f = ChatFixture();
      final c = make(f);
      expect(
        c.sendChip(ChatChip(label: 'ж' * 400, intent: 'balance_now')),
        isTrue,
      );
      await pumpEventQueue();
      expect(chatQuestionMaxLength, 300);
    },
  );
}
