import 'dart:convert';

import 'package:app/core/network/api_client.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/charts/data/charts_api.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../support/charts_json.dart';

// Запросы раздела «Графики»: один путь, метрика и период в параметрах, ответ разбирается типом метрики.

class Rig {
  Rig({
    Map<String, Object?> Function(String metric)? answer,
    StoreScope? scope,
  }) {
    client = ApiClient(
      baseUrl: Uri.parse('http://127.0.0.1:8080'),
      httpClient: MockClient((request) async {
        requests.add(request);
        final metric = request.url.queryParameters['metric'] ?? '';
        return http.Response.bytes(
          utf8.encode(jsonEncode((answer ?? chartJsonFor)(metric))),
          200,
        );
      }),
      readToken: () => 'token-1',
      onUnauthorized: () {},
    );
    api = ChartsApi(client, storeScope: scope);
  }

  final List<http.Request> requests = [];
  late final ApiClient client;
  late final ChartsApi api;
}

void main() {
  test('путь один, он в списке защищённых', () {
    expect(chartsSeriesPath, '/v1/charts/series');
  });

  test('периоды переключателя: 3, 6, 12; по умолчанию 6', () {
    expect(chartMonthChoices, [3, 6, 12]);
    expect(defaultChartMonths, 6);
    expect(chartMonthChoices, contains(defaultChartMonths));
  });

  test(
    'balance: metric=balance, months по умолчанию 6, токен в заголовке',
    () async {
      final r = Rig();
      final chart = await r.api.balance();
      final q = r.requests.single;
      expect(q.method, 'GET');
      expect(q.url.path, '/v1/charts/series');
      expect(q.url.queryParameters, {'metric': 'balance', 'months': '6'});
      expect(q.headers['Authorization'], 'Bearer token-1');
      expect(chart.points, isNotEmpty);
    },
  );

  test('balance и cashflow передают выбранные месяцы', () async {
    final r = Rig();
    await r.api.balance(months: 12);
    await r.api.cashflow(months: 3);
    expect(r.requests[0].url.queryParameters, {
      'metric': 'balance',
      'months': '12',
    });
    expect(r.requests[1].url.queryParameters, {
      'metric': 'cashflow',
      'months': '3',
    });
  });

  test('статьи, дебиторка и платежи идут без months', () async {
    final r = Rig();
    final e = await r.api.expensesByCategory();
    final a = await r.api.receivablesAging();
    final p = await r.api.payments30d();
    expect(r.requests[0].url.queryParameters, {
      'metric': 'expenses_by_category',
    });
    expect(r.requests[1].url.queryParameters, {'metric': 'receivables_aging'});
    expect(r.requests[2].url.queryParameters, {'metric': 'payments_30d'});
    expect(e.items, isNotEmpty);
    expect(a.buckets.length, 6);
    expect(p.weeks.length, 5);
  });

  test(
    'несколько магазинов: один параметр store_ids у делимых рядов',
    () async {
      final scope = StoreScope()
        ..ids = {
          '22222222-2222-4222-8222-222222222222',
          '11111111-1111-4111-8111-111111111111',
        };
      final r = Rig(scope: scope);
      await r.api.cashflow(months: 6);
      await r.api.balance(months: 6);
      expect(
        r.requests[0].url.queryParameters['store_ids'],
        '11111111-1111-4111-8111-111111111111,22222222-2222-4222-8222-222222222222',
      );
      expect(
        r.requests[0].url.queryParameters.containsKey('store_id'),
        isFalse,
      );
      expect(
        r.requests[1].url.queryParameters.containsKey('store_ids'),
        isFalse,
      );
    },
  );

  test(
    'магазин из общего фильтра добавляется только к рядам, которые делятся',
    () async {
      final scope = StoreScope()
        ..ids = {'11111111-1111-4111-8111-111111111111'};
      final r = Rig(scope: scope);
      await r.api.cashflow(months: 6);
      await r.api.expensesByCategory();
      await r.api.expensesLastMonth();
      await r.api.balance(months: 6);
      await r.api.receivablesAging();
      await r.api.payments30d();
      String? store(int i) => r.requests[i].url.queryParameters['store_ids'];
      expect([store(0), store(1), store(2)], everyElement(scope.query));
      expect([store(3), store(4), store(5)], everyElement(isNull));
      // сняли выбор: параметра нет у всех
      scope.ids = {};
      await r.api.cashflow(months: 6);
      expect(
        r.requests.last.url.queryParameters.containsKey('store_ids'),
        isFalse,
      );
    },
  );

  test(
    'расходы за прошлый месяц: тот же путь, period=last_month, без months',
    () async {
      final r = Rig();
      final e = await r.api.expensesLastMonth();
      final q = r.requests.single;
      expect(q.url.path, '/v1/charts/series');
      expect(q.url.queryParameters, {
        'metric': 'expenses_by_category',
        'period': 'last_month',
      });
      expect(q.headers['Authorization'], 'Bearer token-1');
      expect(e.items, isNotEmpty);
    },
  );

  test('остальные запросы параметра period не шлют', () async {
    final r = Rig();
    await r.api.balance();
    await r.api.cashflow();
    await r.api.expensesByCategory();
    await r.api.receivablesAging();
    await r.api.payments30d();
    for (final q in r.requests) {
      expect(q.url.queryParameters.containsKey('period'), isFalse);
    }
  });

  test('ответ не той метрики — ApiBadResponse', () async {
    final r = Rig(answer: (_) => chartJsonFor('balance'));
    expect(r.api.cashflow(), throwsA(isA<ApiBadResponse>()));
    expect(r.api.payments30d(), throwsA(isA<ApiBadResponse>()));
  });

  test('битое тело — ApiBadResponse, а не догадка', () async {
    final r = Rig(answer: (m) => {...chartJsonFor(m), 'summary_text': ''});
    expect(r.api.balance(), throwsA(isA<ApiBadResponse>()));
  });

  test('receivablesDebtors: metric первым, затем bucket, токен в заголовке, ответ разбирается своим типом', () async {
    final r = Rig(
      answer: (m) => m == 'receivables_debtors'
          ? debtorsJson('overdue_1_30')
          : chartJsonFor(m),
    );
    final d = await r.api.receivablesDebtors('overdue_1_30');
    expect(r.requests.single.url.path, chartsSeriesPath);
    // порядок параметров: по префиксу «?metric=…» сервер считает запросы метрик в журнале
    expect(
      r.requests.single.url.query,
      'metric=receivables_debtors&bucket=overdue_1_30',
    );
    expect(r.requests.single.headers['Authorization'], 'Bearer token-1');
    expect(d.bucket, 'overdue_1_30');
    expect(d.items.single.name, 'ООО «Домовой»');
  });

  test('receivablesDebtors: ответ не той метрики — ApiBadResponse', () async {
    final r = Rig(answer: (_) => chartJsonFor('receivables_aging'));
    expect(r.api.receivablesDebtors('current'), throwsA(isA<ApiBadResponse>()));
  });
}
