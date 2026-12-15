import 'dart:convert';

import 'package:app/core/network/api_error.dart';
import 'package:app/features/expenses/data/expenses_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/expenses_fixture.dart';

// Плохие данные в разборе «Расходов»: нет ключа или не тот тип — ApiBadResponse; дата мягкая (null без ошибки), кроме даты платежа
// (её нет — платёж не разобрать); `total_kopecks` обзора допускает null и отсутствие ключа. Закрепляет поведение до и после
// сведения помощников разбора (аудит А5).

Map<String, dynamic> _copy(Object? json) =>
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

Matcher get _bad => throwsA(isA<ApiBadResponse>());

void main() {
  group('обзор', () {
    test('исправный ответ разбирается', () {
      final o = ExpensesOverview.fromJson(_copy(overviewJson()));
      expect(o.categories, isNotEmpty);
      expect(o.totalKopecks, 90000000);
    });

    test(
      'строка периода: берётся из ответа, нет ключа или не строка — пусто',
      () {
        expect(
          ExpensesOverview.fromJson(_copy(overviewJson())).periodLine,
          'С 1 по 15 сентября 2026',
        );
        expect(
          ExpensesOverview.fromJson(
            _copy(overviewJson())..remove('period_line'),
          ).periodLine,
          '',
        );
        expect(
          ExpensesOverview.fromJson(_copy(overviewJson())..['period_line'] = 5)
              .periodLine,
          '',
          reason: 'второстепенная строка не роняет весь экран',
        );
      },
    );

    test('строка периода входит в сравнение: смена периода при тех же суммах обновляет экран', () {
      expect(
        ExpensesOverview.fromJson(_copy(overviewJson())),
        isNot(
          ExpensesOverview.fromJson(
            _copy(overviewJson())
              ..['period_line'] = 'С 1 января по 15 сентября 2026',
          ),
        ),
      );
    });

    test('нет обязательной строки или не строка: ответ повреждён', () {
      for (final key in ['period_label', 'summary_text', 'speech_text']) {
        expect(
          () => ExpensesOverview.fromJson(_copy(overviewJson())..remove(key)),
          _bad,
          reason: 'нет $key',
        );
        expect(
          () => ExpensesOverview.fromJson(_copy(overviewJson())..[key] = 1),
          _bad,
          reason: 'число вместо $key',
        );
      }
    });

    test('нет categories или не список: ответ повреждён', () {
      expect(
        () => ExpensesOverview.fromJson(
          _copy(overviewJson())..remove('categories'),
        ),
        _bad,
      );
      expect(
        () => ExpensesOverview.fromJson(
          _copy(overviewJson())..['categories'] = {},
        ),
        _bad,
      );
      expect(
        () => ExpensesOverview.fromJson(
          _copy(overviewJson())..['categories'] = [3],
        ),
        _bad,
      );
    });

    test(
      'total_kopecks: null и отсутствие ключа дают null, не число — ошибку',
      () {
        expect(
          ExpensesOverview.fromJson(
            _copy(overviewJson())..['total_kopecks'] = null,
          ).totalKopecks,
          isNull,
        );
        expect(
          ExpensesOverview.fromJson(
            _copy(overviewJson())..remove('total_kopecks'),
          ).totalKopecks,
          isNull,
        );
        expect(
          () => ExpensesOverview.fromJson(
            _copy(overviewJson())..['total_kopecks'] = '9',
          ),
          _bad,
        );
      },
    );

    test('as_of мягкая дата: плохая или отсутствующая — null', () {
      for (final v in ['не дата', 7, null]) {
        expect(
          ExpensesOverview.fromJson(_copy(overviewJson())..['as_of'] = v).asOf,
          isNull,
          reason: '$v',
        );
      }
      expect(
        ExpensesOverview.fromJson(_copy(overviewJson())..remove('as_of')).asOf,
        isNull,
      );
    });

    test('сравнение не объект или без поля: ответ повреждён', () {
      expect(
        () => ExpensesOverview.fromJson(
          _copy(overviewJson())..['comparison'] = 'x',
        ),
        _bad,
      );
      final json = _copy(overviewJson());
      (json['comparison'] as Map).remove('total_kopecks');
      expect(() => ExpensesOverview.fromJson(json), _bad);
    });

    test('change_bps сравнения: null допустим, не число — ошибка', () {
      final json = _copy(overviewJson());
      (json['comparison'] as Map)['change_bps'] = null;
      expect(ExpensesOverview.fromJson(json).comparison!.changeBps, isNull);
      (json['comparison'] as Map)['change_bps'] = 'x';
      expect(() => ExpensesOverview.fromJson(json), _bad);
    });

    test('period без ключа key: ответ повреждён', () {
      final json = _copy(overviewJson());
      (json['period'] as Map).remove('key');
      expect(() => ExpensesOverview.fromJson(json), _bad);
    });
  });

  group('статья и платежи', () {
    test('нет name или months: ответ повреждён', () {
      for (final key in ['name', 'months', 'suppliers', 'payments']) {
        expect(
          () => ExpenseCategoryDetail.fromJson(
            _copy(categoryJson())..remove(key),
          ),
          _bad,
          reason: key,
        );
      }
    });

    test('платёж без даты или с плохой датой: ответ повреждён', () {
      for (final bad in [null, 'вчера', 12]) {
        final json = _copy(categoryJson(payments: true));
        ((json['payments'] as List).first as Map)['date'] = bad;
        expect(
          () => ExpenseCategoryDetail.fromJson(json),
          _bad,
          reason: '$bad',
        );
      }
    });

    test('ключ платежа не строка читается пустым, а не ошибкой', () {
      final json = _copy(categoryJson(payments: true));
      ((json['payments'] as List).first as Map)['key'] = 5;
      final d = ExpenseCategoryDetail.fromJson(json);
      expect(d.payments.first.key, '');
    });

    test('сумма платежа не целое: ответ повреждён', () {
      final json = _copy(categoryJson(payments: true));
      ((json['payments'] as List).first as Map)['amount_kopecks'] = '1';
      expect(() => ExpenseCategoryDetail.fromJson(json), _bad);
    });

    test('месяц без selected или partial: ответ повреждён', () {
      for (final key in ['selected', 'partial']) {
        final json = _copy(categoryJson());
        ((json['months'] as List).first as Map).remove(key);
        expect(() => ExpenseCategoryDetail.fromJson(json), _bad, reason: key);
      }
    });
  });

  group('«Требует проверки»', () {
    test('исправный ответ разбирается', () {
      expect(ExpenseReview.fromJson(_copy(reviewJson())).items, hasLength(2));
    });

    test('categories не список строк: ответ повреждён', () {
      expect(
        () => ExpenseReview.fromJson(_copy(reviewJson())..['categories'] = 'x'),
        _bad,
      );
      expect(
        () => ExpenseReview.fromJson(_copy(reviewJson())..['categories'] = [1]),
        _bad,
      );
      expect(
        () => ExpenseReview.fromJson(_copy(reviewJson())..remove('categories')),
        _bad,
      );
    });

    test('нет total_count или items: ответ повреждён', () {
      for (final key in ['total_count', 'items']) {
        expect(
          () => ExpenseReview.fromJson(_copy(reviewJson())..remove(key)),
          _bad,
          reason: key,
        );
      }
    });
  });
}
