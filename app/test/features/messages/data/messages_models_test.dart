import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/control/data/control_models.dart' show Importance;
import 'package:app/features/messages/data/messages_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ответ разбирается: сообщения, важность, сумма, ссылка, «Ещё N»', () {
    final r = ScreenMessages.fromJson({
      'screen': 'tax',
      'items': [
        {
          'id': 'tax.review_payments',
          'key': 'tax.review_payments||year',
          'importance': 'attention',
          'text': 'Платежи без категории на 50 ₽ не приняты в расходы.',
          'amount_kopecks': 5000,
        },
        {
          'id': 'money.cash_gap',
          'key': 'money.cash_gap|30d',
          'importance': 'important',
          'text': 'Возможен кассовый разрыв.',
          'link': {'screen': 'money'},
        },
      ],
      'more': 2,
    });
    expect(r.more, 2);
    expect(r.items.map((m) => m.importance), [
      Importance.attention,
      Importance.important,
    ]);
    expect(r.items[0].amountKopecks, 5000);
    expect(r.items[0].linkScreen, isNull);
    expect(r.items[1].linkScreen, 'money');
  });

  test('незнакомая важность читается как «к сведению», пустой ответ пуст', () {
    final r = ScreenMessages.fromJson({
      'items': [
        {'id': 'x', 'key': 'x', 'importance': 'новая', 'text': 'Текст.'},
      ],
    });
    expect(r.items.single.importance, Importance.info);
    expect(r.more, 0);
    final empty = ScreenMessages.fromJson({'items': <Object?>[], 'more': 0});
    expect(empty.items, isEmpty);
    expect(ScreenMessages.fromJson(<String, dynamic>{}).items, isEmpty);
  });

  test(
    'сообщение-срок: название и день читаются, у обычных сообщений их нет',
    () {
      final r = ScreenMessages.fromJson({
        'items': [
          {
            'id': 'deadline.due',
            'key': 'deadline.due|Налог|2026-10-28',
            'importance': 'attention',
            'text': 'Налог: срок 28 октября, 75 000 ₽',
            'amount_kopecks': 7500000,
            'title': 'Налог',
            'due_date': '2026-10-28',
          },
          {
            'id': 'tax.advances',
            'key': 'tax.advances||year',
            'importance': 'info',
            'text': 'Текст.',
          },
          {
            'id': 'deadline.due',
            'key': 'k',
            'importance': 'info',
            'text': 'Срок с повреждённой датой.',
            'title': 'Срок',
            'due_date': '2026-13-45',
          },
        ],
      });
      expect(r.items[0].title, 'Налог');
      expect(r.items[0].dueDate, CalendarDate(2026, 10, 28));
      expect(r.items[1].title, isNull);
      expect(r.items[1].dueDate, isNull);
      // повреждённая дата не становится датой и не роняет разбор остальных сообщений
      expect(r.items[2].dueDate, isNull);
    },
  );
}
