import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/deadlines/data/deadlines_models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> item({
  Object? title = 'Платежи контрагентам',
  Object? dueDate = '2026-10-06',
  Object? amount = 38000000,
  Object? days = 7,
  Object? nearest = true,
  bool withAmountKey = true,
  bool withDaysKey = true,
}) => {
  'title': title,
  'due_date': dueDate,
  if (withAmountKey) 'amount_kopecks': amount,
  if (withDaysKey) 'days_until_due': days,
  'is_nearest': nearest,
};

Map<String, dynamic> report({Object? asOf = '2026-09-29', Object? items}) => {
  'as_of': asOf,
  'items': items ?? [item()],
};

void expectBad(Map<String, dynamic> json, [String? why]) => expect(
  () => DeadlinesReport.fromJson(json),
  throwsA(isA<ApiBadResponse>()),
  reason: why,
);

void main() {
  group('разбор ответа /reports/deadlines', () {
    test('срок с суммой: все поля', () {
      final r = DeadlinesReport.fromJson(report());
      expect(r.asOf, CalendarDate(2026, 9, 29));
      expect(r.items, hasLength(1));
      final i = r.items.single;
      expect(i.title, 'Платежи контрагентам');
      expect(i.dueDate, CalendarDate(2026, 10, 6));
      expect(i.amountKopecks, 38000000);
      expect(i.daysUntilDue, 7);
      expect(i.isNearest, isTrue);
      expect(r.isEmpty, isFalse);
    });

    test('сумма неизвестна: null остаётся null, а не нулём', () {
      final i = DeadlinesReport.fromJson(
        report(items: [item(amount: null, nearest: false)]),
      ).items.single;
      expect(i.amountKopecks, isNull);
    });

    test('нулевая сумма — это сумма 0, а не «неизвестно»', () {
      final i = DeadlinesReport.fromJson(report(items: [item(amount: 0)]))
          .items
          .single;
      expect(i.amountKopecks, 0);
    });

    test('срок сегодня: 0 дней', () {
      final i = DeadlinesReport.fromJson(report(items: [item(days: 0)]))
          .items
          .single;
      expect(i.daysUntilDue, 0);
    });

    test('порядок сервера сохраняется, несколько ближайших в один день', () {
      final r = DeadlinesReport.fromJson(
        report(
          items: [
            item(title: 'Б', nearest: true),
            item(title: 'А', nearest: true),
            item(title: 'В', dueDate: '2026-10-26', days: 27, nearest: false),
          ],
        ),
      );
      expect([for (final i in r.items) i.title], ['Б', 'А', 'В']);
      expect([for (final i in r.items) i.isNearest], [true, true, false]);
    });

    test('сроков нет: пустой список, as_of известен', () {
      final r = DeadlinesReport.fromJson(report(items: <Object>[]));
      expect(r.isEmpty, isTrue);
      expect(r.asOf, isNotNull);
    });

    test('дата данных неизвестна: все сроки без дней и без «ближайшего»', () {
      final r = DeadlinesReport.fromJson(
        report(
          asOf: null,
          items: [
            item(days: null, nearest: false),
            item(days: null, nearest: false),
          ],
        ),
      );
      expect(r.asOf, isNull);
      expect(
        r.items.every((i) => i.daysUntilDue == null && !i.isNearest),
        isTrue,
      );
    });
  });

  group('расхождения с контрактом — повреждённый ответ', () {
    test('нет ключа as_of', () => expectBad({'items': []}));
    test('as_of не строка', () => expectBad(report(asOf: 20260929)));
    test('as_of не дата', () => expectBad(report(asOf: '2026-02-30')));
    test('items не список', () => expectBad(report(items: 'нет')));
    test('элемент не объект', () => expectBad(report(items: ['срок'])));
    test(
      'название не строка',
      () => expectBad(report(items: [item(title: 5)])),
    );
    test(
      'пустое название',
      () => expectBad(report(items: [item(title: '  ')])),
    );
    test('нет due_date', () => expectBad(report(items: [item(dueDate: null)])));
    test(
      'due_date не дата',
      () => expectBad(report(items: [item(dueDate: '06.10.2026')])),
    );
    test(
      'нет ключа amount_kopecks',
      () => expectBad(report(items: [item(withAmountKey: false)])),
    );
    test(
      'сумма не целое',
      () => expectBad(report(items: [item(amount: '380')])),
    );
    test('сумма дробная', () => expectBad(report(items: [item(amount: 3.5)])));
    test(
      'отрицательная сумма',
      () => expectBad(report(items: [item(amount: -1)])),
    );
    test(
      'нет ключа days_until_due',
      () => expectBad(report(items: [item(withDaysKey: false)])),
    );
    test(
      'нет ключа days_until_due и при неизвестной дате данных: отсутствие ключа не равно null',
      () => expectBad(
        report(
          asOf: null,
          items: [item(withDaysKey: false, days: null, nearest: false)],
        ),
      ),
    );
    test('дни не целое', () => expectBad(report(items: [item(days: '7')])));
    test('отрицательные дни', () => expectBad(report(items: [item(days: -1)])));
    test(
      'дата данных известна, а дней нет',
      () => expectBad(report(items: [item(days: null)])),
    );
    test(
      'дата данных неизвестна, а дни есть',
      () => expectBad(report(asOf: null, items: [item(nearest: false)])),
    );
    test(
      'is_nearest не булево',
      () => expectBad(report(items: [item(nearest: 'да')])),
    );
    test(
      '«ближайший» без даты данных',
      () => expectBad(
        report(asOf: null, items: [item(days: null, nearest: true)]),
      ),
    );
  });

  test('равенство по значению: одинаковый ответ даёт равные объекты', () {
    expect(
      DeadlinesReport.fromJson(report()),
      DeadlinesReport.fromJson(report()),
    );
    expect(
      DeadlinesReport.fromJson(report()),
      isNot(DeadlinesReport.fromJson(report(items: [item(amount: 1)]))),
    );
  });
}
