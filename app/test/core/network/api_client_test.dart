import 'dart:convert';
import 'dart:io';

import 'package:app/core/network/api_client.dart';
import 'package:app/core/network/api_error.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final Uri baseUrl = Uri.parse('http://127.0.0.1:8080');

class Harness {
  Harness(
    Future<http.Response> Function(http.Request) handler, {
    this.token = 'token-1',
    Duration activationTimeout = ApiClient.defaultActivationTimeout,
    Duration requestTimeout = ApiClient.defaultRequestTimeout,
  }) {
    client = ApiClient(
      baseUrl: baseUrl,
      httpClient: MockClient((request) {
        requests.add(request);
        return handler(request);
      }),
      readToken: () => token,
      onUnauthorized: () => unauthorizedCalls++,
      activationTimeout: activationTimeout,
      requestTimeout: requestTimeout,
    );
  }

  late final ApiClient client;
  final List<http.Request> requests = [];
  String? token;
  int unauthorizedCalls = 0;
}

Future<http.Response> ok(http.Request _) async =>
    http.Response('{"ok":true}', 200);

Future<http.Response> status(int code, {String body = '{}'}) async =>
    http.Response.bytes(utf8.encode(body), code);

Future<Object?> thrown(Future<Object?> Function() action) async {
  try {
    await action();
  } on Object catch (e) {
    return e;
  }
  return null;
}

void main() {
  group('Authorization', () {
    test('Bearer ставится на защищённых путях, GET и POST', () async {
      final h = Harness(ok, token: 'abc-token');
      await h.client.getJson('/v1/me');
      await h.client.postJson('/v1/auth/logout');
      await h.client.getJson('/v1/reports/balance');

      expect(h.requests, hasLength(3));
      for (final r in h.requests) {
        expect(r.headers['authorization'], 'Bearer abc-token');
      }
    });

    test(
      '/v1/auth/activate уходит без Authorization, даже если токен есть',
      () async {
        final h = Harness(ok, token: 'abc-token');
        await h.client.postJson(activatePath, body: {'code': 'ABCD-EFGH-JKLM'});

        expect(h.requests.single.headers.containsKey('authorization'), isFalse);
        expect(
          h.requests.single.headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('authorization')),
        );
      },
    );

    test('токен читается при каждом запросе', () async {
      final h = Harness(ok, token: 'first');
      await h.client.getJson('/v1/me');
      h.token = 'second';
      await h.client.getJson('/v1/me');

      expect(h.requests.map((r) => r.headers['authorization']), [
        'Bearer first',
        'Bearer second',
      ]);
    });

    test('без токена защищённый запрос не уходит: ApiUnauthorized, хук не вызывается', () async {
      for (final empty in [null, '']) {
        final h = Harness(ok, token: empty);
        expect(
          await thrown(() => h.client.getJson('/v1/me')),
          isA<ApiUnauthorized>(),
        );
        expect(h.requests, isEmpty);
        expect(h.unauthorizedCalls, 0);
      }
    });

    test('без токена активация уходит', () async {
      final h = Harness(ok, token: null);
      await h.client.postJson(activatePath, body: {'code': 'X'});
      expect(h.requests, hasLength(1));
    });
  });

  group('код активации', () {
    const code = 'K7QM-R2XD-9WPA';

    test('только в теле POST: ни в URL, ни в заголовках', () async {
      final h = Harness(ok, token: null);
      await h.client.postJson(
        activatePath,
        body: {'code': code, 'device_label': 'iOS · iPhone'},
      );

      final r = h.requests.single;
      expect(r.method, 'POST');
      expect(r.url.toString(), isNot(contains(code)));
      expect(r.url.query, isEmpty);
      expect(r.url.path, activatePath);
      for (final entry in r.headers.entries) {
        expect(entry.key, isNot(contains(code)));
        expect(entry.value, isNot(contains(code)));
      }
      expect(jsonDecode(r.body), {
        'code': code,
        'device_label': 'iOS · iPhone',
      });
      expect(r.headers['content-type'], startsWith('application/json'));
    });

    test('у postJson нет параметров запроса', () async {
      final h = Harness(ok);
      await h.client.postJson('/v1/auth/logout');
      expect(h.requests.single.url.hasQuery, isFalse);
      expect(h.requests.single.body, isEmpty);
    });

    test('401 на активации: ApiUnauthorized, без хука', () async {
      final h = Harness(
        (_) => status(401, body: '{"error":"invalid_code"}'),
        token: null,
      );
      expect(
        await thrown(
          () => h.client.postJson(activatePath, body: {'code': code}),
        ),
        isA<ApiUnauthorized>(),
      );
      expect(h.unauthorizedCalls, 0);
    });

    test('401 на активации не вызывает хук и при наличии токена', () async {
      final h = Harness((_) => status(401), token: 'old-token');
      await thrown(() => h.client.postJson(activatePath, body: {'code': code}));
      expect(h.unauthorizedCalls, 0);
    });
  });

  group('перенаправления', () {
    test('followRedirects выключен у каждого запроса', () async {
      final h = Harness(ok);
      await h.client.getJson('/v1/me');
      await h.client.postJson('/v1/auth/logout');
      await h.client.postJson(activatePath, body: {'code': 'X'});
      expect(h.requests.map((r) => r.followRedirects), [false, false, false]);
    });

    test('3xx — ошибка ApiRedirect, а не успех', () async {
      for (final code in [301, 302, 303, 307, 308]) {
        final h = Harness(
          (_) async => http.Response(
            '',
            code,
            headers: {'location': 'http://evil.example/'},
          ),
        );
        final e = await thrown(() => h.client.getJson('/v1/me'));
        expect(e, isA<ApiRedirect>().having((x) => x.status, 'status', code));
        expect(
          h.requests,
          hasLength(1),
          reason: 'второго запроса по Location быть не должно',
        );
      }
    });
  });

  group('401 на защищённом маршруте', () {
    test('вызывает хук один раз', () async {
      final h = Harness((_) => status(401));
      expect(
        await thrown(() => h.client.getJson('/v1/me')),
        isA<ApiUnauthorized>(),
      );
      expect(h.unauthorizedCalls, 1);
    });

    test('параллельные 401 вызывают хук один раз', () async {
      final h = Harness((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return http.Response('{}', 401);
      });
      final results = await Future.wait([
        for (var i = 0; i < 5; i++) thrown(() => h.client.getJson('/v1/me')),
      ]);
      expect(results, everyElement(isA<ApiUnauthorized>()));
      expect(h.requests, hasLength(5));
      expect(h.unauthorizedCalls, 1);
    });

    test(
      'последовательные 401 с тем же токеном тоже вызывают хук один раз',
      () async {
        final h = Harness((_) => status(401));
        await thrown(() => h.client.getJson('/v1/me'));
        await thrown(() => h.client.getJson('/v1/reports/profit'));
        expect(h.unauthorizedCalls, 1);
      },
    );

    test('после входа с новым токеном хук снова срабатывает', () async {
      final h = Harness((_) => status(401), token: 'token-1');
      await thrown(() => h.client.getJson('/v1/me'));
      h.token = 'token-2';
      await thrown(() => h.client.getJson('/v1/me'));
      expect(h.unauthorizedCalls, 2);
    });

    test(
      'запоздавший 401 на старый токен не сбрасывает новую сессию',
      () async {
        late Harness h;
        h = Harness((_) async {
          h.token = 'token-2';
          return http.Response('{}', 401);
        }, token: 'token-1');
        expect(
          await thrown(() => h.client.getJson('/v1/me')),
          isA<ApiUnauthorized>(),
        );
        expect(h.unauthorizedCalls, 0);
      },
    );

    test('остальные ошибки хук не вызывают', () async {
      for (final code in [400, 403, 404, 413, 429, 500, 503, 302]) {
        final h = Harness((_) => status(code));
        await thrown(() => h.client.getJson('/v1/me'));
        expect(h.unauthorizedCalls, 0, reason: 'статус $code');
      }
    });
  });

  group('статусы', () {
    test('соответствие типам ошибок', () async {
      final cases = <int, Matcher>{
        401: isA<ApiUnauthorized>(),
        429: isA<ApiRateLimited>(),
        400: isA<ApiRejected>().having((e) => e.status, 'status', 400),
        413: isA<ApiRejected>().having((e) => e.status, 'status', 413),
        404: isA<ApiRejected>().having((e) => e.status, 'status', 404),
        500: isA<ApiServerError>().having((e) => e.status, 'status', 500),
        503: isA<ApiServerError>().having((e) => e.status, 'status', 503),
      };
      for (final entry in cases.entries) {
        final h = Harness((_) => status(entry.key));
        expect(
          await thrown(() => h.client.getJson('/v1/me')),
          entry.value,
          reason: 'статус ${entry.key}',
        );
      }
    });

    test(
      '429: Retry-After в секундах доходит до ошибки, остальное — null',
      () async {
        final cases = <Map<String, String>, int?>{
          {'Retry-After': '3600'}: 3600,
          {'retry-after': '3600'}: 3600,
          {'Retry-After': ' 120 '}: 120,
          {'Retry-After': '1'}: 1,
          {'Retry-After': '0'}: null,
          {'Retry-After': '-5'}: null,
          {'Retry-After': '1.5'}: null,
          {'Retry-After': 'abc'}: null,
          {'Retry-After': ''}: null,
          {'Retry-After': 'Wed, 21 Oct 2026 07:28:00 GMT'}: null,
          <String, String>{}: null,
        };
        for (final entry in cases.entries) {
          final h = Harness(
            (_) async => http.Response(
              '{"error":"rate_limited"}',
              429,
              headers: entry.key,
            ),
          );
          final error = await thrown(
            () => h.client.postJson('/v1/assistant/chat'),
          );
          expect(error, isA<ApiRateLimited>(), reason: '${entry.key}');
          expect(
            (error! as ApiRateLimited).retryAfterSeconds,
            entry.value,
            reason: '${entry.key}',
          );
          expect(
            error.toString(),
            'ApiRateLimited',
            reason: 'в тексте ошибки только имя типа',
          );
        }
      },
    );

    test('успех: JSON-объект возвращается', () async {
      final h = Harness((_) => status(200, body: '{"name":"Клиент","n":1}'));
      expect(await h.client.getJson('/v1/me'), {'name': 'Клиент', 'n': 1});
    });

    test('204 без тела: пустой объект', () async {
      final h = Harness((_) => status(204, body: ''));
      expect(await h.client.postJson('/v1/auth/logout'), isEmpty);
    });

    test('успех с не-JSON и не-объектом: ApiBadResponse', () async {
      for (final body in ['<html>', '[1,2]', '"строка"', 'null', '{']) {
        final h = Harness((_) => status(200, body: body));
        expect(
          await thrown(() => h.client.getJson('/v1/me')),
          isA<ApiBadResponse>(),
          reason: body,
        );
      }
    });

    test('query попадает в URL у GET', () async {
      final h = Harness(ok);
      await h.client.getJson(
        '/v1/reports/expenses',
        query: {'period': 'month'},
      );
      expect(
        h.requests.single.url.toString(),
        'http://127.0.0.1:8080/v1/reports/expenses?period=month',
      );
    });

    test('путь без / — ошибка программиста', () async {
      final h = Harness(ok);
      expect(() => h.client.getJson('v1/me'), throwsArgumentError);
    });
  });

  group('таймауты и сеть', () {
    test('значения по умолчанию: 10 с для активации, 20 с для остальных', () {
      expect(ApiClient.defaultActivationTimeout, const Duration(seconds: 10));
      expect(ApiClient.defaultRequestTimeout, const Duration(seconds: 20));
      final h = Harness(ok);
      expect(h.client.activationTimeout, const Duration(seconds: 10));
      expect(h.client.requestTimeout, const Duration(seconds: 20));
    });

    test('активация и обычные запросы ждут по-разному', () async {
      Future<http.Response> slow(http.Request _) async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        return http.Response('{}', 200);
      }

      final h = Harness(
        slow,
        activationTimeout: const Duration(milliseconds: 40),
        requestTimeout: const Duration(milliseconds: 600),
      );
      expect(
        await thrown(
          () => h.client.postJson(activatePath, body: {'code': 'X'}),
        ),
        isA<ApiTimeout>(),
      );
      expect(await h.client.getJson('/v1/me'), isEmpty);
    });

    test('обычный запрос тоже ограничен', () async {
      final h = Harness((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        return http.Response('{}', 200);
      }, requestTimeout: const Duration(milliseconds: 40));
      expect(await thrown(() => h.client.getJson('/v1/me')), isA<ApiTimeout>());
    });

    test('таймаут не вызывает хук 401', () async {
      final h = Harness((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return http.Response('{}', 401);
      }, requestTimeout: const Duration(milliseconds: 20));
      await thrown(() => h.client.getJson('/v1/me'));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(h.unauthorizedCalls, 0);
    });

    test('обрыв связи: ApiNetworkError', () async {
      for (final error in <Object>[
        http.ClientException('Connection closed'),
        const SocketException('Connection refused'),
        const HandshakeException('bad certificate'),
        const HttpException('closed'),
      ]) {
        final h = Harness((_) => Future.error(error));
        expect(
          await thrown(() => h.client.getJson('/v1/me')),
          isA<ApiNetworkError>(),
          reason: '$error',
        );
      }
    });
  });

  group('секреты не попадают в ошибки', () {
    const tokenMarker = 'TOKEN-MARKER-7f3a';
    const bodyMarker = 'BODY-MARKER-91bc';
    const codeMarker = 'K7QM-R2XD-9WPA';

    test('тексты исключений не содержат токен, код, тела и адрес', () async {
      final texts = <String>[];
      Future<void> collect(Future<Object?> Function() action) async {
        final e = await thrown(action);
        expect(e, isNotNull);
        texts.add(e.toString());
      }

      for (final code in [302, 400, 401, 413, 429, 500]) {
        final h = Harness(
          (_) async => http.Response(
            '{"error":"$bodyMarker"}',
            code,
            headers: {'location': 'http://$bodyMarker.example/'},
          ),
          token: tokenMarker,
        );
        await collect(() => h.client.getJson('/v1/me'));
        await collect(
          () => h.client.postJson(activatePath, body: {'code': codeMarker}),
        );
      }
      final network = Harness(
        (_) => Future.error(
          http.ClientException(
            '$bodyMarker $tokenMarker',
            Uri.parse('http://x/$tokenMarker'),
          ),
        ),
        token: tokenMarker,
      );
      await collect(() => network.client.getJson('/v1/me'));
      final socket = Harness(
        (_) => Future.error(SocketException('$bodyMarker $tokenMarker')),
        token: tokenMarker,
      );
      await collect(() => socket.client.getJson('/v1/me'));
      final bad = Harness(
        (_) async => http.Response('$bodyMarker not json', 200),
        token: tokenMarker,
      );
      await collect(() => bad.client.getJson('/v1/me'));

      expect(texts, hasLength(15));
      for (final text in texts) {
        for (final secret in [
          tokenMarker,
          bodyMarker,
          codeMarker,
          '127.0.0.1',
          'Bearer',
        ]) {
          expect(text, isNot(contains(secret)), reason: text);
        }
      }
    });
  });
}
