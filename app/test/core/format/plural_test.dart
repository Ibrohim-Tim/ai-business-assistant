import 'package:app/core/format/plural.dart';
import 'package:flutter_test/flutter_test.dart';

// Склонение по числу: 1 / 2–4 / 5+ и исключения 11–14, 21, 22–24, 100, 101, 111–114.

void main() {
  test('pluralRu: форма по числу', () {
    String f(int n) => pluralRu(n, 'платёж', 'платежа', 'платежей');
    expect(f(0), 'платежей');
    expect(f(1), 'платёж');
    expect(f(2), 'платежа');
    expect(f(4), 'платежа');
    expect(f(5), 'платежей');
    expect(f(10), 'платежей');
    expect(f(11), 'платежей');
    expect(f(12), 'платежей');
    expect(f(14), 'платежей');
    expect(f(15), 'платежей');
    expect(f(21), 'платёж');
    expect(f(22), 'платежа');
    expect(f(24), 'платежа');
    expect(f(25), 'платежей');
    expect(f(100), 'платежей');
    expect(f(101), 'платёж');
    expect(f(111), 'платежей');
    expect(f(112), 'платежей');
    expect(f(114), 'платежей');
    expect(f(121), 'платёж');
    expect(f(-1), 'платёж');
    expect(f(-12), 'платежей');
  });

  test('«Ещё N <слово>»: платежи, сроки, сообщения, контрагенты', () {
    expect(morePayments(24), 'Ещё 24 платежа');
    expect(morePayments(1), 'Ещё 1 платёж');
    expect(morePayments(5), 'Ещё 5 платежей');
    expect(moreDeadlines(4), 'Ещё 4 срока');
    expect(moreDeadlines(1), 'Ещё 1 срок');
    expect(moreDeadlines(11), 'Ещё 11 сроков');
    expect(moreDeadlines(21), 'Ещё 21 срок');
    expect(moreMessages(3), 'Ещё 3 сообщения');
    expect(moreMessages(2), 'Ещё 2 сообщения');
    expect(moreMessages(1), 'Ещё 1 сообщение');
    expect(moreMessages(7), 'Ещё 7 сообщений');
    expect(moreCounterparties(2), 'Ещё 2 контрагента');
    expect(moreCounterparties(5), 'Ещё 5 контрагентов');
    expect(moreLabel(3, 'а', 'б', 'в'), 'Ещё 3 б');
  });
}
