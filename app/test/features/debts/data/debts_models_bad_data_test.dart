import 'dart:convert';

import 'package:app/core/network/api_error.dart';
import 'package:app/features/debts/data/debts_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/debts_fixture.dart';

// Поведение разбора «Долгов» на плохих данных (аудит А5): необязательное целое читается как null и при отсутствии ключа (у «Графиков»
// ключ обязателен); плохая присутствующая дата или число — ApiBadResponse.

Map<String, dynamic> _item() =>
    jsonDecode(jsonEncode(itemJson('Контрагент', 1000)))
        as Map<String, dynamic>;

Matcher get _bad => throwsA(isA<ApiBadResponse>());

void main() {
  test('нет ключа необязательного целого: null, а не ошибка', () {
    final json = _item()
      ..remove('oldest_age_days')
      ..remove('term_days');
    final item = DebtItem.fromJson(json);
    expect(item.oldestAgeDays, isNull);
    expect(item.termDays, isNull);
  });

  test('необязательное целое строкой: ошибка', () {
    expect(() => DebtItem.fromJson(_item()..['term_days'] = '14'), _bad);
  });

  test('обязательные поля: нет ключа или не тот тип — ошибка', () {
    for (final key in [
      'counterparty',
      'amount_kopecks',
      'days_overdue',
      'oldest_amount_kopecks',
      'overdue',
    ]) {
      expect(() => DebtItem.fromJson(_item()..remove(key)), _bad, reason: key);
    }
    expect(() => DebtItem.fromJson(_item()..['overdue'] = 1), _bad);
  });

  test('элемент не объект: ошибка', () {
    expect(() => DebtItem.fromJson('x'), _bad);
    expect(() => DebtItem.fromJson(null), _bad);
  });
}
