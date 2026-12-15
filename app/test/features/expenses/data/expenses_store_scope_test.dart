import 'dart:convert';

import 'package:app/core/network/api_client.dart';
import 'package:app/features/expenses/data/expenses_api.dart';
import 'package:app/features/expenses/data/expenses_models.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../support/expenses_fixture.dart';

// Общий фильтр магазина: у «Расходов» к запросу добавляется `store_id`, пока магазин выбран; без выбора запрос прежний.
void main() {
  late List<Uri> urls;
  ExpensesApi build(StoreScope? scope) {
    urls = [];
    return ExpensesApi(
      ApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:8080'),
        httpClient: MockClient((request) async {
          urls.add(request.url);
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(
                request.url.path.endsWith('overview')
                    ? overviewJson()
                    : categoryJson(),
              ),
            ),
            200,
          );
        }),
        readToken: () => 't',
        onUnauthorized: () {},
      ),
      storeScope: scope,
    );
  }

  test('без выбранного магазина параметра нет (запрос прежний)', () async {
    for (final scope in [null, StoreScope()]) {
      final api = build(scope);
      await api.overview(ExpensesRange.month);
      await api.category(
        'Аренда',
        range: ExpensesRange.month,
        by: ExpensesBreakdown.suppliers,
      );
      expect(urls.map((u) => u.queryParameters.containsKey('store_ids')), [
        false,
        false,
      ]);
    }
  });

  test(
    'несколько магазинов уходят и в обзор, и в статью одним параметром',
    () async {
      final scope = StoreScope()
        ..ids = {
          '22222222-2222-4222-8222-222222222222',
          '11111111-1111-4111-8111-111111111111',
        };
      final api = build(scope);
      await api.overview(ExpensesRange.year, period: '2026');
      await api.category(
        'Аренда',
        range: ExpensesRange.year,
        period: '2026',
        by: ExpensesBreakdown.payments,
      );
      for (final u in urls) {
        expect(
          u.queryParameters['store_ids'],
          '11111111-1111-4111-8111-111111111111,22222222-2222-4222-8222-222222222222',
        );
        expect(u.queryParameters.containsKey('store_id'), isFalse);
      }
    },
  );

  test('с выбранным магазином он уходит и в обзор, и в статью', () async {
    final scope = StoreScope()..ids = {'11111111-1111-4111-8111-111111111111'};
    final api = build(scope);
    await api.overview(ExpensesRange.year, period: '2026');
    await api.category(
      'Аренда',
      range: ExpensesRange.year,
      period: '2026',
      by: ExpensesBreakdown.payments,
    );
    for (final u in urls) {
      expect(
        u.queryParameters['store_ids'],
        '11111111-1111-4111-8111-111111111111',
      );
    }
    // выбор сменили: следующий запрос несёт новый магазин, сброс убирает параметр
    scope.ids = {};
    await api.overview(ExpensesRange.year);
    expect(urls.last.queryParameters.containsKey('store_ids'), isFalse);
  });
}
