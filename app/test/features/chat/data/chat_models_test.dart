import 'package:app/features/chat/data/chat_models.dart';
import 'package:app/features/chat/domain/chat_chips.dart';
import 'package:flutter_test/flutter_test.dart';

// Разбор ответа чата: все статусы сервера, терпимость к незнакомым полям и значениям.

Map<String, dynamic> base(
  String status, [
  Map<String, dynamic> more = const {},
]) => {
  'status': status,
  'intent': 'balance_now',
  'period': null,
  'title': '',
  'headline': null,
  'notes': <String>[],
  'items': <Object>[],
  'message': '',
  'as_of': null,
  'data_line': '',
  'stale': false,
  'suggestions': <Object>[],
  'source': 'template',
  ...more,
};

void main() {
  group('статусы', () {
    test('все пять известных статусов', () {
      expect(ChatAnswer.fromJson(base('ok')).status, ChatStatus.ok);
      expect(ChatAnswer.fromJson(base('no_data')).status, ChatStatus.noData);
      expect(ChatAnswer.fromJson(base('refusal')).status, ChatStatus.refusal);
      expect(ChatAnswer.fromJson(base('unclear')).status, ChatStatus.unclear);
      expect(ChatAnswer.fromJson(base('failed')).status, ChatStatus.failed);
    });

    test('незнакомый статус — безопасная заглушка: без цифр, с вариантами', () {
      for (final status in <Object?>[
        'draft',
        'OK',
        'Ok',
        '',
        ' ok',
        5,
        null,
        true,
        <Object>[],
        'ok ',
      ]) {
        final a = ChatAnswer.fromJson({
          ...base('ok', {
            'headline': {'label': 'Остаток', 'value': '1 ₽'},
            'message': 'текст',
          }),
          'status': status,
        });
        expect(a.status, ChatStatus.failed, reason: '$status');
        expect(a.message, chatUnavailableText, reason: '$status');
        expect(
          a.headline,
          isNull,
          reason:
              '$status: данные ответа с непонятным статусом не показываются',
        );
        expect(a.items, isEmpty);
        expect(a.notes, isEmpty);
        expect(a.suggestions, chatStarterChips);
        expect(a.message, isNot(matches(RegExp(r'\d'))));
      }
    });

    test('поля status нет — заглушка', () {
      final json = base('ok')..remove('status');
      expect(ChatAnswer.fromJson(json).status, ChatStatus.failed);
      expect(ChatAnswer.fromJson(json).message, chatUnavailableText);
    });
  });

  group('содержимое', () {
    test('настоящий ответ сервера (пример из ТЗ) разбирается целиком', () {
      final a = ChatAnswer.fromJson({
        'status': 'ok',
        'intent': 'receivables_total',
        'period': null,
        'title': 'Показываю: кто нам должен',
        'headline': {'label': 'Нам должны', 'value': '150 000 ₽'},
        'notes': ['Должников: 2.', 'Из них просрочено: 120 000 ₽.'],
        'items': [
          {
            'name': 'Альфа',
            'detail': 'просрочено на 71 день (больше 60 дней: 70 000 ₽)',
            'amount': '120 000 ₽',
          },
          {'name': 'Гамма', 'detail': 'срок 10 октября', 'amount': '30 000 ₽'},
        ],
        'message': '',
        'as_of': '2026-09-29',
        'data_line': 'Данные на 29 сентября 2026 года',
        'stale': true,
        'suggestions': [
          {
            'label': 'Кто просрочил платёж?',
            'intent': 'receivables_overdue',
            'period': null,
          },
          {
            'label': 'Расходы за месяц',
            'intent': 'expenses_total',
            'period': 'this_month',
          },
        ],
        'source': 'template',
      });
      expect(a.status, ChatStatus.ok);
      expect(a.intent, 'receivables_total');
      expect(a.period, isNull);
      expect(a.title, 'Показываю: кто нам должен');
      expect(
        a.headline,
        const ChatHeadline(label: 'Нам должны', value: '150 000 ₽'),
      );
      expect(a.notes, ['Должников: 2.', 'Из них просрочено: 120 000 ₽.']);
      expect(a.items, hasLength(2));
      expect(
        a.items.first,
        const ChatItem(
          name: 'Альфа',
          detail: 'просрочено на 71 день (больше 60 дней: 70 000 ₽)',
          amount: '120 000 ₽',
        ),
      );
      expect(a.asOf, '2026-09-29');
      expect(a.dataLine, 'Данные на 29 сентября 2026 года');
      expect(a.stale, isTrue);
      expect(a.suggestions, const [
        ChatChip(label: 'Кто просрочил платёж?', intent: 'receivables_overdue'),
        ChatChip(
          label: 'Расходы за месяц',
          intent: 'expenses_total',
          period: 'this_month',
        ),
      ]);
    });

    test('ответ без данных: дата и цифра пусты', () {
      final a = ChatAnswer.fromJson(
        base('no_data', {
          'message': 'Данных пока нет: синхронизация с учётом ещё не прошла.',
        }),
      );
      expect(a.status, ChatStatus.noData);
      expect(a.headline, isNull);
      expect(a.asOf, isNull);
      expect(a.stale, isFalse);
      expect(a.message, startsWith('Данных пока нет'));
    });

    test('незнакомые поля игнорируются, известные не страдают', () {
      final a = ChatAnswer.fromJson(
        base('ok', {
          'новое_поле': {'a': 1},
          'history': [1],
          'source': 'model',
          'extra': null,
        }),
      );
      expect(a.status, ChatStatus.ok);
      expect(a.intent, 'balance_now');
    });

    test('неверные типы полей дают пустые значения, а не исключение', () {
      final a = ChatAnswer.fromJson({
        'status': 'ok',
        'intent': 5,
        'period': 7,
        'title': ['x'],
        'headline': 'строка',
        'notes': 'не список',
        'items': {'a': 1},
        'message': null,
        'as_of': 20260929,
        'data_line': false,
        'stale': 'yes',
        'suggestions': 'нет',
      });
      expect(a.status, ChatStatus.ok);
      expect(a.intent, '');
      expect(a.period, isNull);
      expect(a.title, '');
      expect(a.headline, isNull);
      expect(a.notes, isEmpty);
      expect(a.items, isEmpty);
      expect(a.message, '');
      expect(a.asOf, isNull);
      expect(a.dataLine, '');
      expect(
        a.stale,
        isFalse,
        reason: 'устаревшими считаются только данные с настоящим true',
      );
      expect(a.suggestions, isEmpty);
    });

    test('списки: строки неверной формы пропускаются, остальные остаются', () {
      final a = ChatAnswer.fromJson(
        base('ok', {
          'notes': ['первая', 5, null, '', 'вторая'],
          'items': [
            {'name': 'А', 'detail': 'б', 'amount': 'в'},
            'не объект',
            5,
            {'name': 'Б'},
            {'name': 7, 'detail': null, 'amount': []},
          ],
          'suggestions': [
            {'label': 'Верный', 'intent': 'balance_now', 'period': null},
            {'label': 'Без интента'},
            {'intent': 'balance_now'},
            {'label': '', 'intent': 'balance_now'},
            {'label': 'Пустой интент', 'intent': ''},
            'x',
            {
              'label': 'Незнакомый интент',
              'intent': 'новый_интент',
              'period': '2026-03',
            },
            {'label': 'Период числом', 'intent': 'expenses_total', 'period': 5},
          ],
        }),
      );
      expect(a.notes, ['первая', 'вторая']);
      expect(a.items, const [
        ChatItem(name: 'А', detail: 'б', amount: 'в'),
        ChatItem(name: 'Б', detail: '', amount: ''),
        ChatItem(name: '', detail: '', amount: ''),
      ]);
      expect(a.suggestions, const [
        ChatChip(label: 'Верный', intent: 'balance_now'),
        ChatChip(
          label: 'Незнакомый интент',
          intent: 'новый_интент',
          period: '2026-03',
        ),
        ChatChip(label: 'Период числом', intent: 'expenses_total'),
      ]);
    });

    test('главная цифра: нужны подпись и непустое значение', () {
      ChatHeadline? h(Object? v) =>
          ChatAnswer.fromJson(base('ok', {'headline': v})).headline;
      expect(
        h({'label': 'Остаток', 'value': '1 ₽'}),
        const ChatHeadline(label: 'Остаток', value: '1 ₽'),
      );
      expect(h({'label': 'Остаток'}), isNull);
      expect(h({'value': '1 ₽'}), isNull);
      expect(h({'label': 'Остаток', 'value': ''}), isNull);
      expect(h({'label': 5, 'value': '1'}), isNull);
      expect(h(null), isNull);
      expect(h({'label': 'Остаток', 'value': '1 ₽', 'extra': 1}), isNotNull);
    });

    test('пустая строка в периоде — нет периода', () {
      expect(ChatAnswer.fromJson(base('ok', {'period': ''})).period, isNull);
      expect(
        ChatAnswer.fromJson(base('ok', {'period': 'last_month'})).period,
        'last_month',
      );
    });
  });

  group('чип', () {
    test('тело запроса: период только когда он есть', () {
      expect(
        const ChatChip(
          label: 'Сколько на счетах?',
          intent: 'balance_now',
        ).toJson(),
        {'intent': 'balance_now'},
      );
      expect(
        const ChatChip(
          label: 'Расходы',
          intent: 'expenses_total',
          period: 'last_month',
        ).toJson(),
        {'intent': 'expenses_total', 'period': 'last_month'},
      );
    });
  });
}
