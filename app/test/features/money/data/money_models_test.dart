import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/money/data/money_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/money_fixture.dart';

Map<String, Object?> valid() => forecastJson(30);

void main() {
  test(
    'полный ответ: сценарии, вердикт, история, минимум и событие разбираются',
    () {
      final f = MoneyForecast.fromJson(valid());
      expect(f.asOf, CalendarDate(2026, 9, 29));
      expect(f.scenarios.map((s) => s.key), [
        'conservative',
        'expected',
        'optimistic',
      ]);
      expect(f.verdict!.kind, 'gap');
      expect(f.verdict!.date, CalendarDate(2026, 9, 30));
      // слова плашки и день минимума приходят с сервера
      expect(f.verdict!.minDate, CalendarDate(2026, 10, 3));
      expect(f.verdict!.headline, 'Возможен кассовый разрыв');
      expect(f.verdict!.detail, startsWith('С 30'));
      expect(f.verdict!.reason, startsWith('Причина: просрочено'));
      expect(f.history, hasLength(46));
      expect(f.history.last.date, CalendarDate(2026, 9, 29));
      expect(f.scenarios[0].minBalance, -71200000);
      expect(f.scenarios[0].minDate, CalendarDate(2026, 10, 3));
      expect(f.receiptsWindow, 252000000);
      expect(f.events.first.kind, 'overdue');
      expect(f.firstNegativeDate, CalendarDate(2026, 9, 30));
    },
  );

  test('данных нет: даты нет, прогноз пуст, сообщение сохранено', () {
    final f = MoneyForecast.fromJson(noMoneyForecastJson);
    expect(f.asOf, isNull);
    expect(f.scenarios, isEmpty);
    expect(f.verdict, isNull);
    expect(f.message, 'Данных пока нет');
  });

  test('поступлений нет: доходы пусты, а не нули', () {
    final f = MoneyForecast.fromJson(forecastJson(30, receiptsWindow: null));
    expect(f.receiptsWindow, isNull);
    expect(f.scenarios[1].income, isNull);
    expect(f.scenarios[1].dailyIncome, isNull);
  });

  group('повреждённый ответ отвергается целиком', () {
    final cases = <String, void Function(Map<String, Object?>)>{
      'нет вердикта': (j) => j['verdict'] = null,
      'два сценария': (j) => (j['scenarios'] as List).removeLast(),
      'порядок сценариев': (j) {
        final s = j['scenarios'] as List;
        final first = s[0];
        s[0] = s[1];
        s[1] = first;
      },
      'короткий ряд': (j) => ((j['scenarios'] as List)[1] as Map)['series'] =
          (((j['scenarios'] as List)[1] as Map)['series'] as List).sublist(
            0,
            10,
          ),
      'нет остатка': (j) => j['balance_kopecks'] = null,
      'плохая дата': (j) => j['as_of'] = '29.09.2026',
    };
    cases.forEach((name, mutate) {
      test(name, () {
        final json = valid();
        mutate(json);
        expect(
          () => MoneyForecast.fromJson(json),
          throwsA(anyOf(isA<FormatException>(), isA<TypeError>())),
        );
      });
    });
  });

  test('первая дата минуса — самая ранняя среди сценариев', () {
    final json = forecastJson(30, kind: MoneyCase.cautious);
    expect(
      MoneyForecast.fromJson(json).firstNegativeDate,
      CalendarDate(2026, 10, 2),
    );
    expect(
      MoneyForecast.fromJson(forecastJson(30, kind: MoneyCase.enough))
          .firstNegativeDate,
      isNull,
    );
  });

  test('движение денег: поля и пустой ответ', () {
    final f = MoneyFlow.fromJson(moneyFlowJson);
    expect(f.opening, 15000000);
    expect(f.partial, isTrue);
    expect(f.from, CalendarDate(2026, 9, 1));
    expect(f.unexplained, 0);
    expect(f.cardTransit, isNull, reason: 'старый ответ без поля');
    expect(
      MoneyFlow.fromJson({...moneyFlowJson, 'card_transit_kopecks': -2500})
          .cardTransit,
      -2500,
    );
    final empty = MoneyFlow.fromJson({
      'as_of': null,
      'message': 'Данных пока нет',
    });
    expect(empty.asOf, isNull);
    expect(empty.message, 'Данных пока нет');
  });
}
