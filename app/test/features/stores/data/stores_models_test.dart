import 'dart:convert';

import 'package:app/features/stores/data/stores_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/stores_fixture.dart';

// Плохие данные в разборе «Магазинов»: разбор по приведению типов, поэтому плохое значение даёт ошибку приведения или
// FormatException (cubit читает обе как «ответ повреждён»); необязательные поля с `as T?` и умолчанием не ломают ответ. Закрепляет
// поведение до и после сведения помощников разбора (аудит А5).

Map<String, dynamic> _copy(Object? json) =>
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

Matcher get _corrupt =>
    throwsA(anyOf(isA<FormatException>(), isA<TypeError>()));

void main() {
  test('исправные ответы разбираются', () {
    expect(Dimensions.fromJson(_copy(dimensionsJson())).stores, isNotEmpty);
    expect(
      StoresOverview.fromJson(_copy(overviewJson('year'))).stores,
      isNotEmpty,
    );
    expect(StoreCard.fromJson(_copy(storeJson(s1Id, 'year'))).store, isNotNull);
    expect(
      EmployeesReport.fromJson(_copy(employeesJson())).employees,
      isNotEmpty,
    );
  });

  group('справочник', () {
    test('нет обязательного поля магазина или не тот тип: ответ повреждён', () {
      for (final key in ['id', 'code', 'name', 'area_m2']) {
        final json = _copy(dimensionsJson());
        ((json['stores'] as List).first as Map).remove(key);
        expect(() => Dimensions.fromJson(json), _corrupt, reason: 'нет $key');
      }
      final json = _copy(dimensionsJson());
      ((json['stores'] as List).first as Map)['area_m2'] = '10';
      expect(() => Dimensions.fromJson(json), _corrupt);
    });

    test('дата открытия обязательна, закрытия нет: null — работает', () {
      final json = _copy(dimensionsJson());
      ((json['stores'] as List).first as Map)['opened_on'] = null;
      expect(() => Dimensions.fromJson(json), _corrupt);
      final ok = _copy(dimensionsJson());
      ((ok['stores'] as List).first as Map)['closed_on'] = null;
      expect(Dimensions.fromJson(ok).stores.first.closedOn, isNull);
    });

    test('плохая дата: FormatException, не дата-строка: ошибка типа', () {
      final json = _copy(dimensionsJson());
      ((json['stores'] as List).first as Map)['opened_on'] = 'вчера';
      expect(() => Dimensions.fromJson(json), throwsFormatException);
      ((json['stores'] as List).first as Map)['opened_on'] = 5;
      expect(() => Dimensions.fromJson(json), throwsA(isA<TypeError>()));
    });

    test('stores не список или null: пустой список, не список — ошибка', () {
      expect(
        Dimensions.fromJson(_copy(dimensionsJson())..['stores'] = null).stores,
        isEmpty,
      );
      expect(
        () => Dimensions.fromJson(_copy(dimensionsJson())..['stores'] = 'x'),
        _corrupt,
      );
      expect(
        () => Dimensions.fromJson(_copy(dimensionsJson())..['stores'] = [1]),
        _corrupt,
      );
    });

    test('адрес и происхождение необязательны', () {
      final json = _copy(dimensionsJson());
      final s = (json['stores'] as List).first as Map;
      s
        ..remove('address')
        ..remove('origin');
      final info = Dimensions.fromJson(json).stores.first;
      expect(info.address, '');
      expect(info.origin, testOrigin);
    });
  });

  group('обзор', () {
    test('необязательные поля читаются умолчаниями', () {
      final json = _copy(overviewJson('year'))
        ..remove('has_split')
        ..remove('label')
        ..remove('partial')
        ..remove('total')
        ..remove('shared_expenses_kopecks');
      final o = StoresOverview.fromJson(json);
      expect(o.hasSplit, isFalse);
      expect(o.label, '');
      expect(o.totalRevenue, 0);
      expect(o.shared, 0);
    });

    test('as_of: плохая дата — FormatException, пусто — null', () {
      expect(
        () => StoresOverview.fromJson(
          _copy(overviewJson('year'))..['as_of'] = 'x',
        ),
        throwsFormatException,
      );
      expect(
        StoresOverview.fromJson(_copy(overviewJson('year'))..['as_of'] = null)
            .asOf,
        isNull,
      );
    });

    test('месяц без ключа month или строка не объект: ответ повреждён', () {
      final json = _copy(overviewJson('year'));
      ((json['months'] as List).first as Map).remove('month');
      expect(() => StoresOverview.fromJson(json), _corrupt);
      expect(
        () => StoresOverview.fromJson(
          _copy(overviewJson('year'))..['stores'] = [5],
        ),
        _corrupt,
      );
    });

    test('число в необязательном поле не того типа: ошибка приведения', () {
      expect(
        () => StoresOverview.fromJson(
          _copy(overviewJson('year'))..['shared_expenses_kopecks'] = 'x',
        ),
        _corrupt,
      );
    });
  });

  group('карточка и сотрудники', () {
    test('сотрудник без даты приёма: ответ повреждён', () {
      final json = _copy(employeesJson());
      ((json['employees'] as List).first as Map)['hired_on'] = null;
      expect(() => EmployeesReport.fromJson(json), _corrupt);
    });

    test('уволен: null допустим, плохая дата — FormatException', () {
      final json = _copy(employeesJson());
      ((json['employees'] as List).first as Map)['fired_on'] = null;
      expect(EmployeesReport.fromJson(json).employees.first.firedOn, isNull);
      ((json['employees'] as List).first as Map)['fired_on'] = 'x';
      expect(() => EmployeesReport.fromJson(json), throwsFormatException);
    });

    test('categories карточки не список: ошибка приведения', () {
      expect(
        () => StoreCard.fromJson(
          _copy(storeJson(s1Id, 'year'))..['categories'] = 'x',
        ),
        _corrupt,
      );
    });
  });
}
