import 'dart:convert';

import 'package:app/core/network/api_client.dart';
import 'package:app/core/network/api_error.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Ответы подписки на защищённых запросах: `403 subscription_inactive` и `503 subscription_unavailable` вызывают свои хуки
// и дают свои типы ошибок; любые другие `403` и `503` остаются обычными отказами и хуков не вызывают.

class Harness {
  Harness(this.response, {this.token = 'token-1'}) {
    client = ApiClient(
      baseUrl: Uri.parse('http://127.0.0.1:8080'),
      httpClient: MockClient((request) async {
        requests.add(request);
        return response(request);
      }),
      readToken: () => token,
      onUnauthorized: () => unauthorized++,
      onSubscriptionInactive: () => inactive++,
      onSubscriptionUnavailable: () => unavailable++,
    );
  }

  final Future<http.Response> Function(http.Request) response;
  String? token;
  final List<http.Request> requests = [];
  int unauthorized = 0;
  int inactive = 0;
  int unavailable = 0;
  late final ApiClient client;
}

Future<http.Response> reply(int status, String body) async =>
    http.Response.bytes(utf8.encode(body), status);

Future<Object?> thrown(Future<Object?> Function() action) async {
  try {
    await action();
  } on Object catch (e) {
    return e;
  }
  return null;
}

const String inactiveBody = '{"error":"subscription_inactive"}';
const String unavailableBody = '{"error":"subscription_unavailable"}';

void main() {
  group('403 subscription_inactive', () {
    test(
      'ApiSubscriptionInactive и один вызов хука, сессия не сбрасывается',
      () async {
        final h = Harness((_) => reply(403, inactiveBody));
        final error = await thrown(
          () => h.client.getJson('/v1/reports/balance'),
        );
        expect(error, isA<ApiSubscriptionInactive>());
        expect(error, isA<ApiAccessClosed>());
        expect(h.inactive, 1);
        expect(h.unavailable, 0);
        expect(h.unauthorized, 0);
      },
    );

    test('любой защищённый запрос: GET и POST, отчёт и ассистент', () async {
      final h = Harness((_) => reply(403, inactiveBody));
      for (final path in [
        '/v1/reports/balance',
        '/v1/reports/deadlines',
        '/v1/assistant/daily-insight',
      ]) {
        expect(
          await thrown(() => h.client.getJson(path)),
          isA<ApiSubscriptionInactive>(),
          reason: path,
        );
      }
      expect(
        await thrown(
          () => h.client.postJson('/v1/assistant/ask', body: {'q': 'x'}),
        ),
        isA<ApiSubscriptionInactive>(),
      );
      expect(h.inactive, 4);
    });

    test('тело с лишними полями и пробелами всё равно распознаётся', () async {
      final h = Harness(
        (_) => reply(403, ' { "error" : "subscription_inactive", "x": 1 } '),
      );
      expect(
        await thrown(() => h.client.getJson('/v1/reports/balance')),
        isA<ApiSubscriptionInactive>(),
      );
    });

    for (final body in [
      '',
      '{}',
      'subscription_inactive',
      '{"error":"forbidden"}',
      '{"error":"subscription_unavailable"}',
      '{"error":"SUBSCRIPTION_INACTIVE"}',
      '{"error":5}',
      '{"error":null}',
      '{"message":"subscription_inactive"}',
      '["subscription_inactive"]',
      '{"error":"subscription_inactive"',
    ]) {
      test('другой 403 (тело «$body») — обычный отказ, хуков нет', () async {
        final h = Harness((_) => reply(403, body));
        final error = await thrown(
          () => h.client.getJson('/v1/reports/balance'),
        );
        expect(error, isA<ApiRejected>());
        expect((error! as ApiRejected).status, 403);
        expect(h.inactive + h.unavailable + h.unauthorized, 0);
      });
    }

    test('тело не UTF-8 не роняет разбор: обычный отказ', () async {
      final h = Harness(
        (_) async => http.Response.bytes([0xff, 0xfe, 0x00], 403),
      );
      expect(
        await thrown(() => h.client.getJson('/v1/reports/balance')),
        isA<ApiRejected>(),
      );
      expect(h.inactive, 0);
    });

    test('токен уже сменился: ошибка есть, хук не вызывается', () async {
      final h = Harness((_) async {
        return reply(403, inactiveBody);
      });
      h.token = 'token-1';
      final future = h.client.getJson('/v1/reports/balance');
      h.token = 'token-2';
      expect(await thrown(() => future), isA<ApiSubscriptionInactive>());
      expect(h.inactive, 0);
    });

    test('без токена запрос не уходит', () async {
      final h = Harness((_) => reply(403, inactiveBody), token: null);
      expect(
        await thrown(() => h.client.getJson('/v1/reports/balance')),
        isA<ApiUnauthorized>(),
      );
      expect(h.requests, isEmpty);
      expect(h.inactive, 0);
    });

    test(
      'параллельные запросы: хук на каждый ответ (повторы гасит AuthCubit)',
      () async {
        final h = Harness((_) => reply(403, inactiveBody));
        await Future.wait([
          thrown(() => h.client.getJson('/v1/reports/balance')),
          thrown(() => h.client.getJson('/v1/assistant/daily-insight')),
        ]);
        expect(h.inactive, 2);
      },
    );
  });

  group('503 subscription_unavailable', () {
    test('ApiSubscriptionUnavailable и один вызов хука', () async {
      final h = Harness((_) => reply(503, unavailableBody));
      final error = await thrown(
        () => h.client.getJson('/v1/reports/deadlines'),
      );
      expect(error, isA<ApiSubscriptionUnavailable>());
      expect(error, isA<ApiAccessClosed>());
      expect(h.unavailable, 1);
      expect(h.inactive, 0);
      expect(h.unauthorized, 0);
    });

    for (final body in [
      '',
      '{}',
      'Service Unavailable',
      '{"error":"internal_error"}',
      '{"error":"subscription_inactive"}',
      '{"error":["subscription_unavailable"]}',
    ]) {
      test('другой 503 (тело «$body») — ApiServerError, хуков нет', () async {
        final h = Harness((_) => reply(503, body));
        final error = await thrown(
          () => h.client.getJson('/v1/reports/balance'),
        );
        expect(error, isA<ApiServerError>());
        expect((error! as ApiServerError).status, 503);
        expect(h.inactive + h.unavailable + h.unauthorized, 0);
      });
    }

    test('токен уже сменился: хук не вызывается', () async {
      final h = Harness((_) => reply(503, unavailableBody));
      final future = h.client.getJson('/v1/reports/balance');
      h.token = 'token-2';
      expect(await thrown(() => future), isA<ApiSubscriptionUnavailable>());
      expect(h.unavailable, 0);
    });
  });

  group('остальное не изменилось', () {
    test('403 с телом подписки при 503-коде и наоборот не путаются', () async {
      final a = Harness((_) => reply(503, inactiveBody));
      expect(
        await thrown(() => a.client.getJson('/v1/reports/balance')),
        isA<ApiServerError>(),
      );
      final b = Harness((_) => reply(403, unavailableBody));
      expect(
        await thrown(() => b.client.getJson('/v1/reports/balance')),
        isA<ApiRejected>(),
      );
      expect(a.inactive + a.unavailable + b.inactive + b.unavailable, 0);
    });

    test(
      '401 по-прежнему сбрасывает сессию и не вызывает хуков подписки',
      () async {
        final h = Harness((_) => reply(401, inactiveBody));
        expect(
          await thrown(() => h.client.getJson('/v1/reports/balance')),
          isA<ApiUnauthorized>(),
        );
        expect(h.unauthorized, 1);
        expect(h.inactive + h.unavailable, 0);
      },
    );

    test('клиент без хуков подписки не падает', () async {
      final client = ApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:8080'),
        httpClient: MockClient((_) => reply(403, inactiveBody)),
        readToken: () => 't',
        onUnauthorized: () {},
      );
      expect(
        await thrown(() => client.getJson('/v1/reports/balance')),
        isA<ApiSubscriptionInactive>(),
      );
    });

    test('в тексте ошибок нет тела ответа', () {
      for (final e in const [
        ApiSubscriptionInactive(),
        ApiSubscriptionUnavailable(),
      ]) {
        expect(e.toString(), isNot(contains('subscription_')));
        expect(e.toString(), isNot(contains('{')));
      }
    });

    test('значения error в клиенте совпадают с контрактом сервера', () {
      expect(subscriptionInactiveError, 'subscription_inactive');
      expect(subscriptionUnavailableError, 'subscription_unavailable');
    });
  });
}
