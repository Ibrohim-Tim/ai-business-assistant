import 'dart:convert';

import 'package:app/core/network/api_client.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/deadlines/data/deadlines_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class Setup {
  Setup(this.response) {
    api = DeadlinesApi(
      ApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:8080'),
        httpClient: MockClient((request) async {
          requests.add(request);
          return response(request);
        }),
        readToken: () => 'session-token',
        onUnauthorized: () => unauthorized++,
      ),
    );
  }

  final Future<http.Response> Function(http.Request) response;
  final List<http.Request> requests = [];
  int unauthorized = 0;
  late final DeadlinesApi api;
}

Future<http.Response> json(int status, Object body) async =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

const body = {
  'as_of': '2026-09-29',
  'items': [
    {
      'title': 'Платежи контрагентам',
      'due_date': '2026-10-06',
      'amount_kopecks': 38000000,
      'days_until_due': 7,
      'is_nearest': true,
    },
  ],
};

Future<Object?> thrown(Future<Object?> Function() action) async {
  try {
    await action();
  } on Object catch (e) {
    return e;
  }
  return null;
}

void main() {
  test(
    'GET /v1/reports/deadlines с токеном сессии, без тела и без параметров',
    () async {
      final s = Setup((_) => json(200, body));
      final report = await s.api.deadlines();
      expect(report.items.single.title, 'Платежи контрагентам');
      final r = s.requests.single;
      expect(r.method, 'GET');
      expect(r.url.path, '/v1/reports/deadlines');
      expect(r.url.hasQuery, isFalse);
      expect(r.headers['Authorization'], 'Bearer session-token');
      expect(r.body, isEmpty);
    },
  );

  test('401 сообщает о конце сессии и бросает ApiUnauthorized', () async {
    final s = Setup((_) => json(401, {'error': 'unauthorized'}));
    expect(await thrown(s.api.deadlines), isA<ApiUnauthorized>());
    expect(s.unauthorized, 1);
  });

  test('500, 429 и обрыв — типизированные ошибки без текста ответа', () async {
    final s500 = Setup((_) => json(500, {'error': 'internal_error'}));
    expect(await thrown(s500.api.deadlines), isA<ApiServerError>());
    final s429 = Setup((_) => json(429, {'error': 'rate_limited'}));
    expect(await thrown(s429.api.deadlines), isA<ApiRateLimited>());
    final sNet = Setup((_) => throw http.ClientException('нет сети'));
    expect(await thrown(sNet.api.deadlines), isA<ApiNetworkError>());
  });

  test('200 с телом вне контракта — ApiBadResponse', () async {
    final s = Setup((_) => json(200, {'items': []}));
    expect(await thrown(s.api.deadlines), isA<ApiBadResponse>());
    final notObject = Setup((_) => json(200, [1, 2]));
    expect(await thrown(notObject.api.deadlines), isA<ApiBadResponse>());
  });
}
