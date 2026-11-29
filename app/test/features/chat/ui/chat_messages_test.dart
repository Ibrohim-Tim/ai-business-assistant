import 'package:app/features/chat/bloc/chat_state.dart';
import 'package:app/features/chat/data/chat_models.dart';
import 'package:app/features/chat/domain/chat_chips.dart';
import 'package:app/features/chat/ui/chat_messages.dart';
import 'package:flutter_test/flutter_test.dart';

// Тексты ошибок чата и стартовые чипы.

/// Интенты данных сервера (backend/internal/chat, каталог версии 1) и те из них, что принимают период.
const Set<String> serverDataIntents = {
  'balance_now',
  'balance_change',
  'balance_runway',
  'receivables_total',
  'receivables_overdue',
  'payables_total',
  'payables_overdue',
  'payables_due_week',
  'deadlines_next',
  'expenses_total',
  'expenses_change',
  'expenses_top',
  'income_total',
  'profit_total',
  'profit_change',
  'overview',
};
const Set<String> periodIntents = {
  'expenses_total',
  'expenses_change',
  'expenses_top',
  'income_total',
  'profit_total',
  'profit_change',
};

void main() {
  group('тексты ошибок', () {
    test(
      'у каждого вида ошибки свой понятный текст без цифр и текстов сервера',
      () {
        final texts = {
          for (final f in ChatFailure.values)
            f: chatFailureText(f, retryAfterSeconds: null),
        };
        expect(
          texts.values.toSet(),
          hasLength(ChatFailure.values.length),
          reason: 'тексты различаются',
        );
        expect(texts[ChatFailure.network], contains('Нет связи'));
        expect(texts[ChatFailure.server], contains('временно недоступен'));
        expect(texts[ChatFailure.rejected], contains('Выберите вопрос'));
        for (final t in texts.values) {
          expect(t, isNot(matches(RegExp(r'\d'))));
        }
      },
    );

    test(
      '429: срок из Retry-After округляется вверх до минут, от часа — часы',
      () {
        String t(int? s) =>
            chatFailureText(ChatFailure.rateLimited, retryAfterSeconds: s);
        expect(t(null), 'Слишком много вопросов. Попробуйте чуть позже.');
        expect(t(0), 'Слишком много вопросов. Попробуйте чуть позже.');
        expect(t(-3), 'Слишком много вопросов. Попробуйте чуть позже.');
        expect(t(1), 'Слишком много вопросов. Попробуйте через 1 мин.');
        expect(t(60), 'Слишком много вопросов. Попробуйте через 1 мин.');
        expect(t(61), 'Слишком много вопросов. Попробуйте через 2 мин.');
        expect(t(1800), 'Слишком много вопросов. Попробуйте через 30 мин.');
        expect(t(3540), 'Слишком много вопросов. Попробуйте через 59 мин.');
        expect(t(3541), 'Слишком много вопросов. Попробуйте через 1 ч.');
        expect(t(3600), 'Слишком много вопросов. Попробуйте через 1 ч.');
        expect(t(3601), 'Слишком много вопросов. Попробуйте через 2 ч.');
        expect(t(7200), 'Слишком много вопросов. Попробуйте через 2 ч.');
      },
    );

    test('Retry-After у других видов ошибок в текст не попадает', () {
      for (final f in ChatFailure.values.where(
        (f) => f != ChatFailure.rateLimited,
      )) {
        expect(
          chatFailureText(f, retryAfterSeconds: 1800),
          chatFailureText(f),
          reason: '$f',
        );
      }
    });

    test('повтор: нет связи, таймаут и сервер — да; 429 и 400 — нет', () {
      expect(
        {for (final f in ChatFailure.values) f: f.canRetry},
        {
          ChatFailure.network: true,
          ChatFailure.timeout: true,
          ChatFailure.server: true,
          ChatFailure.rateLimited: false,
          ChatFailure.rejected: false,
        },
      );
    });
  });

  group('стартовые чипы', () {
    test(
      'четыре раздела по порядку: деньги, долги, расходы и прибыль, сроки',
      () {
        expect(
          [for (final g in chatChipGroups) g.title],
          ['Деньги', 'Долги', 'Расходы и прибыль', 'Сроки'],
        );
      },
    );

    test('десять вопросов владельца и «Расходы за прошлый месяц»', () {
      expect(
        [
          for (final g in chatChipGroups) [for (final c in g.chips) c.label],
        ],
        [
          ['Сколько на счетах?', 'На сколько хватит денег?'],
          ['Кто мне должен?', 'Кто просрочил платёж?', 'Что я должен?'],
          [
            'Расходы за месяц',
            'Расходы за прошлый месяц',
            'Куда уходят деньги?',
            'Прибыль за месяц',
          ],
          ['Ближайшие сроки', 'Какие платежи на этой неделе?'],
        ],
      );
      expect(chatStarterChips, hasLength(11));
    });

    test('у каждого чипа интент из каталога сервера; период только у интентов с периодом и допустимого вида', () {
      final labels = <String>{};
      for (final c in chatStarterChips) {
        expect(serverDataIntents, contains(c.intent), reason: c.label);
        expect(
          labels.add(c.label),
          isTrue,
          reason: 'подпись ${c.label} повторяется',
        );
        if (periodIntents.contains(c.intent)) {
          expect(c.period, anyOf('this_month', 'last_month'), reason: c.label);
        } else {
          expect(c.period, isNull, reason: c.label);
        }
      }
    });

    test(
      'периоды чипов: «за месяц» — этот месяц, «за прошлый месяц» — прошлый',
      () {
        ChatChip chip(String label) =>
            chatStarterChips.firstWhere((c) => c.label == label);
        expect(chip('Расходы за месяц').period, 'this_month');
        expect(chip('Расходы за прошлый месяц').period, 'last_month');
        expect(chip('Расходы за прошлый месяц').intent, 'expenses_total');
        expect(chip('Куда уходят деньги?').period, 'this_month');
        expect(chip('Прибыль за месяц').period, 'this_month');
      },
    );

    test('приветствие и безопасный текст — утверждённые тексты', () {
      expect(
        chatGreeting,
        'Спросите про деньги, долги или сроки. Отвечаю по вашим данным.',
      );
      expect(chatUnavailableText, isNotEmpty);
      expect(ChatAnswer.unavailable().suggestions, chatStarterChips);
    });
  });
}
