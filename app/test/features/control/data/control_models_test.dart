import 'dart:convert';

import 'package:app/core/network/api_error.dart';
import 'package:app/features/control/data/control_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/control_fixture.dart';

// Плохие данные в разборе «Контроля»: нет ключа или не тот тип — ApiBadResponse (ошибка секции); дата мягкая: плохая или
// отсутствующая даёт null без ошибки. Тесты закрепляют поведение до и после сведения помощников разбора (аудит А5).

Map<String, dynamic> _copy(Object? json) =>
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

Matcher get _bad => throwsA(isA<ApiBadResponse>());

void main() {
  group('список находок', () {
    test('исправный ответ разбирается', () {
      final list = ControlList.fromJson(_copy(listJson()));
      expect(list.findings, hasLength(3));
      expect(list.important, 1);
    });

    test('нет ключа findings, counts или resolved_count: ответ повреждён', () {
      for (final key in ['findings', 'counts', 'resolved_count', 'resolved']) {
        final json = _copy(listJson())..remove(key);
        expect(() => ControlList.fromJson(json), _bad, reason: key);
      }
    });

    test('findings не список или элемент не объект', () {
      expect(
        () => ControlList.fromJson(_copy(listJson())..['findings'] = 'x'),
        _bad,
      );
      expect(
        () => ControlList.fromJson(_copy(listJson())..['findings'] = [1]),
        _bad,
      );
      expect(
        () => ControlList.fromJson(_copy(listJson())..['findings'] = null),
        _bad,
      );
    });

    test('счётчик не целое', () {
      final json = _copy(listJson());
      (json['counts'] as Map)['important'] = '1';
      expect(() => ControlList.fromJson(json), _bad);
      final json2 = _copy(listJson())..['resolved_count'] = null;
      expect(() => ControlList.fromJson(json2), _bad);
    });

    test('counts не объект', () {
      expect(
        () => ControlList.fromJson(_copy(listJson())..['counts'] = [1]),
        _bad,
      );
    });

    test('дата as_of мягкая: плохая, пустая или не строка — null', () {
      for (final v in [null, 'не дата', 5, '2026-13-40']) {
        final list = ControlList.fromJson(_copy(listJson(asOf: v)));
        expect(list.asOf, isNull, reason: '$v');
      }
      expect(ControlList.fromJson(_copy(listJson())).asOf, isNotNull);
    });
  });

  group('находка', () {
    test('нет обязательной строки или не строка: ответ повреждён', () {
      for (final key in ['id', 'key', 'title', 'headline', 'question']) {
        expect(
          () => ControlFinding.fromJson(_copy(findingJson())..remove(key)),
          _bad,
          reason: 'нет $key',
        );
        expect(
          () => ControlFinding.fromJson(_copy(findingJson())..[key] = 7),
          _bad,
          reason: 'число вместо $key',
        );
      }
    });

    test(
      'пустая строка допустима (строгий разбор строки не режет пробелы)',
      () {
        final f = ControlFinding.fromJson(_copy(findingJson())..['title'] = '');
        expect(f.title, '');
      },
    );

    test('facts: null — пусто, не список или не объект — ответ повреждён', () {
      expect(ControlFinding.fromJson(_copy(findingJson())).facts, isEmpty);
      expect(
        () => ControlFinding.fromJson(_copy(findingJson())..['facts'] = 'x'),
        _bad,
      );
      expect(
        () => ControlFinding.fromJson(_copy(findingJson())..['facts'] = [1]),
        _bad,
      );
      final full = _copy(findingJson(full: true));
      ((full['facts'] as List).first as Map).remove('value');
      expect(() => ControlFinding.fromJson(full), _bad);
    });

    test('chart не объект или точка без значения: ответ повреждён', () {
      expect(
        () => ControlFinding.fromJson(_copy(findingJson())..['chart'] = 'x'),
        _bad,
      );
      final full = _copy(findingJson(full: true));
      (((full['chart'] as Map)['points'] as List).first as Map).remove(
        'value_kopecks',
      );
      expect(() => ControlFinding.fromJson(full), _bad);
    });

    test('незнакомые важность и статус читаются безопасно, не ошибкой', () {
      final f = ControlFinding.fromJson(
        _copy(findingJson())
          ..['importance'] = 'новая'
          ..['status'] = 'новый',
      );
      expect(f.status, FindingStatus.open);
    });
  });

  group('качество данных', () {
    test('нет coverage или checks: ответ повреждён', () {
      for (final key in ['coverage', 'checks']) {
        expect(
          () => ControlQuality.fromJson(_copy(qualityJson())..remove(key)),
          _bad,
          reason: key,
        );
      }
    });

    test('элемент покрытия без счётчика: ответ повреждён', () {
      final json = _copy(qualityJson());
      ((json['coverage'] as List).first as Map).remove('count');
      expect(() => ControlQuality.fromJson(json), _bad);
    });
  });
}
