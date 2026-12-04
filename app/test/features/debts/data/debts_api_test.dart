import 'dart:convert';

import 'package:app/core/network/api_client.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/debts/data/debts_api.dart';
import 'package:app/features/debts/data/debts_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../support/debts_fixture.dart';

// Запросы «Долгов» через настоящий ApiClient: пути, параметры, тела, ошибки.

class Setup {
  Setup(this.response) {
    api = DebtsApi(
      ApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:8080'),
        httpClient: MockClient((r) async {
          requests.add(r);
          return response(r);
        }),
        readToken: () => 'session-token',
        onUnauthorized: () {},
      ),
    );
  }

  final http.Response Function(http.Request) response;
  final List<http.Request> requests = [];
  late final DebtsApi api;
}

http.Response ok(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

void main() {
  test('список: путь и все параметры', () async {
    final s = Setup((_) => ok(overviewJson()));
    await s.api.overview(
      const DebtQuery(
        side: DebtSide.suppliers,
        sort: DebtSort.age,
        filter: DebtFilter.overdue,
        hideSmall: true,
        hideAdvances: true,
        text: '  Иван ',
      ),
      limit: 10,
      offset: 20,
    );
    final r = s.requests.single;
    expect(r.method, 'GET');
    expect(r.url.path, '/v1/debts');
    expect(r.url.queryParameters, {
      'side': 'suppliers',
      'sort': 'age',
      'filter': 'overdue',
      'hide_small': '1',
      'hide_advances': '1',
      'q': 'Иван',
      'limit': '10',
      'offset': '20',
    });
    expect(r.headers['authorization'], 'Bearer session-token');
  });

  test('умолчания: без поиска параметра q нет', () async {
    final s = Setup((_) => ok(overviewJson()));
    await s.api.overview(const DebtQuery(side: DebtSide.customers));
    expect(s.requests.single.url.queryParameters.containsKey('q'), isFalse);
    expect(s.requests.single.url.queryParameters['hide_small'], '0');
  });

  test('карточка: имя с кавычками и пробелами доходит целиком', () async {
    final s = Setup((_) => ok(cardJson(name: 'ООО «Меридиан»')));
    final c = await s.api.card(DebtSide.customers, 'ООО «Меридиан»');
    expect(c.counterparty, 'ООО «Меридиан»');
    expect(s.requests.single.url.queryParameters, {
      'side': 'customers',
      'name': 'ООО «Меридиан»',
    });
    expect(s.requests.single.url.path, '/v1/debts/counterparty');
  });

  test('срок: PUT с телом и DELETE с параметрами', () async {
    final s = Setup((_) => ok(cardJson(source: 'counterparty', term: 30)));
    final c = await s.api.setTerm(DebtSide.suppliers, 'Поставщик 001', 30);
    expect(c.termDays, 30);
    final put = s.requests.single;
    expect(put.method, 'PUT');
    expect(put.url.path, '/v1/debts/term');
    expect(jsonDecode(put.body), {
      'side': 'suppliers',
      'counterparty': 'Поставщик 001',
      'days': 30,
    });
    await s.api.clearTerm(DebtSide.suppliers, 'Поставщик 001');
    final del = s.requests.last;
    expect(del.method, 'DELETE');
    expect(del.url.path, '/v1/debts/term');
    expect(del.url.queryParameters, {
      'side': 'suppliers',
      'name': 'Поставщик 001',
    });
  });

  test('ошибки сервера не раскрывают текст', () async {
    final s = Setup((_) => ok({'error': 'not_found'}, 404));
    await expectLater(
      s.api.card(DebtSide.customers, 'x'),
      throwsA(isA<ApiRejected>()),
    );
    final broken = Setup((_) => ok({'total_kopecks': 'x'}));
    await expectLater(
      broken.api.overview(const DebtQuery(side: DebtSide.customers)),
      throwsA(isA<ApiBadResponse>()),
    );
  });
}
