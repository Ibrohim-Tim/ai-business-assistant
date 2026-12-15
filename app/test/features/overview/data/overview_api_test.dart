import 'dart:convert';

import 'package:app/core/network/api_client.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/overview/data/overview_api.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class Setup {
  Setup(this.response, {StoreScope? scope}) {
    api = OverviewApi(
      ApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:8080'),
        httpClient: MockClient((request) async {
          requests.add(request);
          return response(request);
        }),
        readToken: () => 'session-token',
        onUnauthorized: () => unauthorized++,
      ),
      storeScope: scope,
    );
  }

  final Future<http.Response> Function(http.Request) response;
  final List<http.Request> requests = [];
  int unauthorized = 0;
  late final OverviewApi api;
}

Future<http.Response> json(int status, Object body) async =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

const card = {
  'status': 'all_clear',
  'variant': 'calm',
  'rule': '',
  'tone': '',
  'main': 'Всё стабильно: ничего тревожного не найдено.',
  'source': 'template',
  'notes': <String>[],
  'others': <String>[],
  'as_of': '2026-09-29',
};

const balance = {
  'as_of': '2026-09-29',
  'balance_kopecks': 150012345,
  'change_30d_kopecks': null,
  'history': <Object>[],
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
  group('dailyInsight', () {
    test('GET на свой маршрут с Bearer, без тела и параметров', () async {
      final s = Setup((_) => json(200, card));
      final result = await s.api.dailyInsight();

      expect(result.status, InsightStatus.allClear);
      final r = s.requests.single;
      expect(r.method, 'GET');
      expect(r.url.path, '/v1/assistant/daily-insight');
      expect(r.url.hasQuery, isFalse);
      expect(r.headers['authorization'], 'Bearer session-token');
      expect(r.body, isEmpty);
    });

    test('429 → ApiRateLimited (квота карточки)', () async {
      final s = Setup((_) => json(429, {'error': 'rate_limited'}));
      expect(await thrown(s.api.dailyInsight), isA<ApiRateLimited>());
      expect(s.unauthorized, 0);
    });

    test('401 → ApiUnauthorized и один сброс сессии', () async {
      final s = Setup((_) => json(401, {'error': 'unauthorized'}));
      expect(await thrown(s.api.dailyInsight), isA<ApiUnauthorized>());
      expect(s.unauthorized, 1);
    });

    test('500 → ApiServerError', () async {
      final s = Setup((_) => json(500, {'error': 'internal_error'}));
      expect(await thrown(s.api.dailyInsight), isA<ApiServerError>());
    });

    test('200 с повреждённым телом → ApiBadResponse', () async {
      expect(
        await thrown(
          Setup((_) => json(200, {'status': 'flag'})).api.dailyInsight,
        ),
        isA<ApiBadResponse>(),
      );
      expect(
        await thrown(
          Setup((_) async => http.Response('<html>', 200)).api.dailyInsight,
        ),
        isA<ApiBadResponse>(),
      );
    });
  });

  group('balance', () {
    test('GET /v1/reports/balance с Bearer', () async {
      final s = Setup((_) => json(200, balance));
      final result = await s.api.balance();

      expect(result.balanceKopecks, 150012345);
      final r = s.requests.single;
      expect(r.method, 'GET');
      expect(r.url.path, '/v1/reports/balance');
      expect(r.headers['authorization'], 'Bearer session-token');
    });

    test(
      '500 → ApiServerError, 401 → ApiUnauthorized, мусор → ApiBadResponse',
      () async {
        expect(
          await thrown(
            Setup((_) => json(500, {'error': 'internal_error'})).api.balance,
          ),
          isA<ApiServerError>(),
        );
        expect(
          await thrown(
            Setup((_) => json(401, {'error': 'unauthorized'})).api.balance,
          ),
          isA<ApiUnauthorized>(),
        );
        expect(
          await thrown(
            Setup((_) => json(200, {'as_of': 'вчера', 'balance_kopecks': 1}))
                .api
                .balance,
          ),
          isA<ApiBadResponse>(),
        );
      },
    );
  });

  test(
    'плитки: несколько магазинов уходят одним параметром по возрастанию',
    () async {
      final scope = StoreScope()
        ..ids = {
          '33333333-3333-4333-8333-333333333333',
          '11111111-1111-4111-8111-111111111111',
        };
      final s = Setup(
        (r) => json(200, {'as_of': null, 'tiles': <Object?>[]}),
        scope: scope,
      );
      await s.api.highlights();
      expect(s.requests.last.url.queryParameters, {
        'store_ids': '11111111-1111-4111-8111-111111111111,33333333-3333-4333-8333-333333333333',
      });
      expect(
        s.requests.last.url.queryParameters.containsKey('store_id'),
        isFalse,
      );
    },
  );

  test('плитки: store_ids только при выбранном магазине', () async {
    final scope = StoreScope();
    final s = Setup(
      (r) => json(200, {'as_of': null, 'tiles': <Object?>[]}),
      scope: scope,
    );
    await s.api.highlights();
    expect(
      s.requests.last.url.queryParameters.containsKey('store_ids'),
      isFalse,
    );
    scope.ids = {'22222222-2222-4222-8222-222222222222'};
    await s.api.highlights();
    expect(s.requests.last.url.queryParameters, {'store_ids': scope.query});
  });
}
