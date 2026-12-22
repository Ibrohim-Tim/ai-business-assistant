import 'dart:convert';

import 'package:app/features/tax/data/tax_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/tax_fixture.dart';

// Плохие данные в разборе «Налогов»: разбор по приведению типов, поэтому плохое значение даёт ошибку приведения или
// FormatException (cubit читает обе как «ответ повреждён»); поля с `as T?` и умолчанием не ломают ответ. Закрепляет поведение до и
// после сведения помощников разбора (аудит А5).

Map<String, dynamic> _copy(Object? json) =>
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

Matcher get _corrupt =>
    throwsA(anyOf(isA<FormatException>(), isA<TypeError>()));

String get _period =>
    ((taxOverviewJson()['quarters']! as List).first as Map)['key'] as String;

void main() {
  test('исправные ответы разбираются', () {
    expect(TaxOverview.fromJson(_copy(taxOverviewJson())).quarters, isNotEmpty);
    expect(TaxUsn.fromJson(_copy(taxUsnJson(_period))).period, _period);
    expect(
      TaxCalendar.fromJson(_copy(taxCalendarJson('all'))).items,
      isNotEmpty,
    );
  });

  test('излишек авансов: старый сервер без поля даёт ноль, новый читается', () {
    final old = TaxOverview.fromJson(_copy(taxOverviewJson()));
    expect(old.yearOverpaid, 0);
    expect(old.quarters.map((q) => q.overpaid), everyElement(0));
    final usnOld = _copy(taxUsnJson(_period))..remove('overpaid_kopecks');
    expect(TaxUsn.fromJson(usnOld).overpaid, 0);
    final json = _copy(taxOverviewJson(overpaid: true));
    final over = TaxOverview.fromJson(json);
    expect(over.yearOverpaid, 3500000);
    expect(over.quarters.map((q) => q.overpaid), [0, 0, 4000000, 3500000]);
    expect(over.quarters.map((q) => q.increment), [1500000, 7000000, 0, 0]);
    expect(
      TaxUsn.fromJson(_copy(taxUsnJson('m9', overpaid: true))).overpaid,
      4000000,
    );
  });

  test('НДС в доходе: старый сервер без полей даёт ноль, новый читается', () {
    final old = TaxOverview.fromJson(_copy(taxOverviewJson()));
    expect(old.quarters.map((q) => q.vatInIncome), everyElement(0));
    final usnOld = TaxUsn.fromJson(
      _copy(taxUsnJson(_period))
        ..remove('vat_in_income_kopecks')
        ..remove('income_with_vat_kopecks'),
    );
    expect(usnOld.vatInIncome, 0);
    expect(usnOld.incomeWithVat, 0);
    final usn = TaxUsn.fromJson(_copy(taxUsnJson('m9', vat: true)));
    expect(usn.vatInIncome, 600000);
    expect(usn.incomeWithVat, usn.income + 600000);
    final json = _copy(taxOverviewJson());
    final q = (json['quarters']! as List<Object?>).first! as Map;
    q['vat_in_income_kopecks'] = 500;
    q['income_with_vat_kopecks'] = 1500500;
    final over = TaxOverview.fromJson(json);
    expect(over.quarters.first.vatInIncome, 500);
    expect(over.quarters.first.incomeWithVat, 1500500);
  });

  group('обзор', () {
    test('нет disclaimer: ответ повреждён', () {
      expect(
        () => TaxOverview.fromJson(
          _copy(taxOverviewJson())..remove('disclaimer'),
        ),
        _corrupt,
      );
    });

    test('квартал без обязательной суммы или с суммой строкой', () {
      final json = _copy(taxOverviewJson());
      ((json['quarters'] as List).first as Map).remove('tax_kopecks');
      expect(() => TaxOverview.fromJson(json), _corrupt);
      final json2 = _copy(taxOverviewJson());
      ((json2['quarters'] as List).first as Map)['tax_kopecks'] = '1';
      expect(() => TaxOverview.fromJson(json2), _corrupt);
    });

    test('quarters не список: ошибка, null — пустой список', () {
      expect(
        () =>
            TaxOverview.fromJson(_copy(taxOverviewJson())..['quarters'] = 'x'),
        _corrupt,
      );
      expect(
        TaxOverview.fromJson(_copy(taxOverviewJson())..['quarters'] = null)
            .quarters,
        isEmpty,
      );
    });

    test('as_of: плохая дата — FormatException, пусто — null', () {
      expect(
        () => TaxOverview.fromJson(_copy(taxOverviewJson())..['as_of'] = 'x'),
        throwsFormatException,
      );
      expect(
        TaxOverview.fromJson(_copy(taxOverviewJson())..['as_of'] = null).asOf,
        isNull,
      );
    });

    test('ближайший платёж без даты срока: ответ повреждён', () {
      final json = _copy(taxOverviewJson());
      (json['next_payment'] as Map)['due_date'] = null;
      expect(() => TaxOverview.fromJson(json), _corrupt);
    });
  });

  group('режим расчёта', () {
    test('«доходы» читается как режим без расходов, остальное как «доходы минус расходы»', () {
      final income = TaxOverview.fromJson(_copy(taxOverviewJson(income: true)));
      expect(income.regime, taxRegimeIncome);
      expect(income.incomeOnly, isTrue);
      expect(income.rateBps, 100);
      expect(income.minTaxBps, 0);
      final plain = TaxOverview.fromJson(_copy(taxOverviewJson()));
      expect(plain.regime, taxRegimeIncomeExpense);
      expect(plain.incomeOnly, isFalse);
      final json = _copy(taxOverviewJson());
      (json['profile'] as Map).remove('regime');
      expect(TaxOverview.fromJson(json).incomeOnly, isFalse);
      (json['profile'] as Map)['regime'] = 'что-то новое';
      expect(TaxOverview.fromJson(json).incomeOnly, isFalse);
    });

    test('расчёт: режим из ответа; без поля прежний вид', () {
      expect(
        TaxUsn.fromJson(_copy(taxUsnJson(_period, income: true))).incomeOnly,
        isTrue,
      );
      expect(TaxUsn.fromJson(_copy(taxUsnJson(_period))).incomeOnly, isFalse);
      final json = _copy(taxUsnJson(_period, income: true))..remove('regime');
      expect(TaxUsn.fromJson(json).incomeOnly, isFalse);
    });
  });

  group('расчёт УСН', () {
    test('нет обязательного числа: ответ повреждён', () {
      for (final key in [
        'income_kopecks',
        'tax_kopecks',
        'min_applies',
        'rate_bps',
        'disclaimer',
        'period',
      ]) {
        expect(
          () => TaxUsn.fromJson(_copy(taxUsnJson(_period))..remove(key)),
          _corrupt,
          reason: key,
        );
      }
    });

    test('необязательные поля читаются умолчаниями', () {
      final json = _copy(taxUsnJson(_period))
        ..remove('label')
        ..remove('year')
        ..remove('partial')
        ..remove('paid_note');
      final usn = TaxUsn.fromJson(json);
      expect(usn.label, '');
      expect(usn.year, 0);
      expect(usn.partial, isFalse);
      expect(usn.paidNote, '');
    });

    test('строка таблицы без категории или суммы: ответ повреждён', () {
      final json = _copy(taxUsnJson(_period));
      final lines = json['included'] as List;
      (lines.first as Map).remove('amount_kopecks');
      expect(() => TaxUsn.fromJson(json), _corrupt);
    });
  });

  group('календарь', () {
    test('срок без даты, с плохой датой или без дней: ответ повреждён', () {
      final json = _copy(taxCalendarJson('all'));
      ((json['items'] as List).first as Map)['due_date'] = null;
      expect(() => TaxCalendar.fromJson(json), _corrupt);
      final json2 = _copy(taxCalendarJson('all'));
      ((json2['items'] as List).first as Map)['due_date'] = 'x';
      expect(() => TaxCalendar.fromJson(json2), throwsFormatException);
      final json3 = _copy(taxCalendarJson('all'));
      ((json3['items'] as List).first as Map).remove('days_until_due');
      expect(() => TaxCalendar.fromJson(json3), _corrupt);
    });

    test('сумма срока: null — сумма неизвестна, строка — ошибка', () {
      final json = _copy(taxCalendarJson('all'));
      ((json['items'] as List).first as Map)['amount_kopecks'] = null;
      expect(TaxCalendar.fromJson(json).items.first.amount, isNull);
      ((json['items'] as List).first as Map)['amount_kopecks'] = '5';
      expect(() => TaxCalendar.fromJson(json), _corrupt);
    });

    test('вид срока: «payment» — платёж, любой другой — нет', () {
      final json = _copy(taxCalendarJson('all'));
      ((json['items'] as List).first as Map)['kind'] = 'payment';
      expect(TaxCalendar.fromJson(json).items.first.isPayment, isTrue);
      ((json['items'] as List).first as Map)['kind'] = 'что-то новое';
      expect(TaxCalendar.fromJson(json).items.first.isPayment, isFalse);
    });

    test('нет disclaimer: ответ повреждён', () {
      expect(
        () => TaxCalendar.fromJson(
          _copy(taxCalendarJson('all'))..remove('disclaimer'),
        ),
        _corrupt,
      );
    });
  });
}
