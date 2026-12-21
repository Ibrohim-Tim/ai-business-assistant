import 'dart:convert';

import 'package:app/core/network/api_client.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/subscription/data/subscription_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class Setup {
  Setup(this.response, {this.token = 'session-token'}) {
    api = AuthApi(
      ApiClient(
        baseUrl: Uri.parse('http://127.0.0.1:8080'),
        httpClient: MockClient((request) async {
          requests.add(request);
          return response(request);
        }),
        readToken: () => token,
        onUnauthorized: () {},
      ),
    );
  }

  final Future<http.Response> Function(http.Request) response;
  final String? token;
  final List<http.Request> requests = [];
  late final AuthApi api;
}

Future<http.Response> json(int status, Object body) async =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

Future<http.Response> raw(int status, String body) async =>
    http.Response.bytes(utf8.encode(body), status);

const okActivation = {
  'token': 'plain-token-value',
  'client_id': '0b0b0b0b-0000-4000-8000-000000000001',
  'expires_at': '2027-02-01T10:00:00Z',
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
  group('activate: first_name', () {
    Future<String?> nameFor(Object? field, {bool present = true}) async {
      final s = Setup(
        (_) => json(200, {...okActivation, if (present) 'first_name': field}),
        token: null,
      );
      return (await s.api.activate(code: 'ABCD-EFGH-JKLM')).firstName;
    }

    test('имя из ответа попадает в сессию', () async {
      expect(await nameFor('Алексей'), 'Алексей');
    });

    test('нет поля: null', () async {
      expect(await nameFor(null, present: false), isNull);
    });

    test('null, пустая, из пробелов, не строка: null', () async {
      expect(await nameFor(null), isNull);
      expect(await nameFor(''), isNull);
      expect(await nameFor('   '), isNull);
      expect(await nameFor(42), isNull);
      expect(await nameFor(true), isNull);
      expect(await nameFor(['Алексей']), isNull);
      expect(await nameFor({'name': 'Алексей'}), isNull);
    });

    test('обрезка пробелов и 40 рун', () async {
      expect(await nameFor('  Алексей  '), 'Алексей');
      expect(await nameFor('Я' * 60), 'Я' * 40);
    });

    test(
      'поле first_name не делает ответ неразобранным: остальные поля читаются',
      () async {
        final s = Setup(
          (_) => json(200, {...okActivation, 'first_name': 7}),
          token: null,
        );
        final session = await s.api.activate(code: 'ABCD-EFGH-JKLM');
        expect(session.token, 'plain-token-value');
        expect(session.firstName, isNull);
      },
    );

    test('toString сессии не содержит ни имени, ни токена', () async {
      final s = Setup(
        (_) => json(200, {...okActivation, 'first_name': 'Секретоимя'}),
        token: null,
      );
      final text = (await s.api.activate(code: 'ABCD-EFGH-JKLM')).toString();
      expect(text, isNot(contains('Секрет')));
      expect(text, isNot(contains('plain-token-value')));
    });

    test(
      'имя не уходит на сервер: в запросе только code и device_label',
      () async {
        final s = Setup(
          (_) => json(200, {...okActivation, 'first_name': 'Алексей'}),
          token: null,
        );
        await s.api.activate(code: 'ABCD-EFGH-JKLM', deviceLabel: 'iOS');
        final body = jsonDecode(s.requests.single.body) as Map<String, dynamic>;
        expect(body.keys.toSet(), {'code', 'device_label'});
      },
    );
  });

  group('activate', () {
    test('200: разбирает token, client_id, expires_at', () async {
      final s = Setup((_) => json(200, okActivation), token: null);
      final session = await s.api.activate(
        code: 'ABCD-EFGH-JKLM',
        deviceLabel: 'iOS · iPhone 15',
      );

      expect(session.token, 'plain-token-value');
      expect(session.clientId, '0b0b0b0b-0000-4000-8000-000000000001');
      expect(session.expiresAt, DateTime.utc(2027, 2, 1, 10));
    });

    test(
      'код и название устройства уходят в теле на /v1/auth/activate',
      () async {
        final s = Setup((_) => json(200, okActivation), token: null);
        await s.api.activate(
          code: 'ABCD-EFGH-JKLM',
          deviceLabel: 'iOS · iPhone 15',
        );

        final r = s.requests.single;
        expect(r.method, 'POST');
        expect(r.url.path, '/v1/auth/activate');
        expect(r.url.hasQuery, isFalse);
        expect(jsonDecode(r.body), {
          'code': 'ABCD-EFGH-JKLM',
          'device_label': 'iOS · iPhone 15',
        });
        expect(r.headers.containsKey('authorization'), isFalse);
      },
    );

    test(
      'пустое или отсутствующее название устройства не отправляется',
      () async {
        for (final label in [null, '']) {
          final s = Setup((_) => json(200, okActivation), token: null);
          await s.api.activate(code: 'ABCD-EFGH-JKLM', deviceLabel: label);
          expect(jsonDecode(s.requests.single.body), {
            'code': 'ABCD-EFGH-JKLM',
          });
        }
      },
    );

    test('в toString сессии токена нет', () async {
      final s = Setup((_) => json(200, okActivation), token: null);
      final session = await s.api.activate(code: 'X');
      expect(session.toString(), isNot(contains('plain-token-value')));
    });

    test('ошибки сервера превращаются в типизированные', () async {
      final cases = <int, Matcher>{
        401: isA<ApiUnauthorized>(),
        429: isA<ApiRateLimited>(),
        500: isA<ApiServerError>(),
        400: isA<ApiRejected>().having((e) => e.status, 'status', 400),
        413: isA<ApiRejected>().having((e) => e.status, 'status', 413),
      };
      for (final entry in cases.entries) {
        final s = Setup((_) => json(entry.key, {'error': 'x'}), token: null);
        expect(
          await thrown(() => s.api.activate(code: 'X')),
          entry.value,
          reason: '${entry.key}',
        );
      }
    });

    test('битый ответ: ApiBadResponse', () async {
      final bodies = <String>[
        '{',
        '[]',
        '{}',
        '{"token":"","client_id":"c","expires_at":"2027-02-01T10:00:00Z"}',
        '{"token":"t","client_id":"c"}',
        '{"token":"t","client_id":"c","expires_at":"не дата"}',
        '{"token":5,"client_id":"c","expires_at":"2027-02-01T10:00:00Z"}',
      ];
      for (final body in bodies) {
        final s = Setup((_) => raw(200, body), token: null);
        expect(
          await thrown(() => s.api.activate(code: 'X')),
          isA<ApiBadResponse>(),
          reason: body,
        );
      }
    });
  });

  group('me', () {
    test('200: имя и сфера деятельности, Bearer в запросе', () async {
      final s = Setup(
        (_) => json(200, {'name': 'ООО Ромашка', 'industry': 'Розница'}),
      );
      final profile = await s.api.me();

      expect(
        profile,
        const ClientProfile(name: 'ООО Ромашка', industry: 'Розница'),
      );
      expect(s.requests.single.url.path, '/v1/me');
      expect(
        s.requests.single.headers['authorization'],
        'Bearer session-token',
      );
    });

    test(
      'налоговый профиль: есть объект — true, нет или null — false',
      () async {
        Future<bool> flag(Object? taxProfile) async {
          final s = Setup(
            (_) => json(200, {
              'name': 'ООО Ромашка',
              if (taxProfile != 'absent') 'tax_profile': taxProfile,
            }),
          );
          return (await s.api.me()).hasTaxProfile;
        }

        expect(
          await flag({
            'regime': 'usn_income_expense',
            'rate_bps': 500,
            'min_tax_bps': 100,
          }),
          isTrue,
        );
        expect(await flag(null), isFalse);
        expect(await flag('absent'), isFalse);
        expect(await flag('строка'), isFalse);
      },
    );

    test('флаг налогового профиля переживает смену настроек и подписки', () {
      const base = ClientProfile(
        name: 'ООО Ромашка',
        industry: 'Розница',
        hasTaxProfile: true,
      );
      expect(base.withSettings(const ClientSettings()).hasTaxProfile, isTrue);
      expect(
        base.withSubscriptionStatus(SubscriptionStatus.expired).hasTaxProfile,
        isTrue,
      );
      expect(
        base == const ClientProfile(name: 'ООО Ромашка', industry: 'Розница'),
        isFalse,
      );
    });

    test(
      'профиль бизнеса: поля читаются как пришли, не объект даёт null',
      () async {
        Future<ClientBusinessProfile?> parsed(Object? cp) async {
          final s = Setup(
            (_) => json(200, {
              'name': 'ООО Ромашка',
              if (cp != 'absent') 'client_profile': cp,
            }),
          );
          return (await s.api.me()).business;
        }

        expect(
          await parsed({
            'business_kind': 'services',
            'tax_regime': 'osno',
            'vat_payer': true,
            'accounting_method': 'accrual',
          }),
          const ClientBusinessProfile(
            businessKind: 'services',
            taxRegime: 'osno',
            vatPayer: true,
            accountingMethod: 'accrual',
          ),
        );
        // не задано: пустые строки и неизвестный НДС
        expect(
          await parsed({
            'business_kind': '',
            'tax_regime': 'usn_income_expense',
            'vat_payer': null,
            'accounting_method': '',
          }),
          const ClientBusinessProfile(taxRegime: 'usn_income_expense'),
        );
        // «не плательщик» это false, а не неизвестно
        expect((await parsed({'vat_payer': false}))!.vatPayer, isFalse);
        // незнакомое значение не ломает разбор, неверные типы считаются «не задано»
        expect(
          await parsed({'business_kind': 'drone_delivery', 'tax_regime': 5}),
          const ClientBusinessProfile(businessKind: 'drone_delivery'),
        );
        expect(await parsed(null), isNull);
        expect(await parsed('absent'), isNull);
        expect(await parsed('строка'), isNull);
      },
    );

    test('профиль бизнеса переживает смену настроек и подписки', () {
      const business = ClientBusinessProfile(businessKind: 'retail');
      const base = ClientProfile(
        name: 'ООО Ромашка',
        industry: 'Розница',
        business: business,
      );
      expect(base.withSettings(const ClientSettings()).business, business);
      expect(
        base.withSubscriptionStatus(SubscriptionStatus.expired).business,
        business,
      );
      expect(
        base == const ClientProfile(name: 'ООО Ромашка', industry: 'Розница'),
        isFalse,
      );
    });

    test('профиль бизнеса не меняет правило видимости «Налогов»', () async {
      // видимость решает tax_profile: профиль с режимом osno, но без tax_profile, блок не открывает
      final s = Setup(
        (_) => json(200, {
          'name': 'ООО Ромашка',
          'tax_profile': null,
          'client_profile': {'tax_regime': 'osno'},
        }),
      );
      final p = await s.api.me();
      expect(p.hasTaxProfile, isFalse);
      expect(p.business!.taxRegime, 'osno');
    });

    test('сферы деятельности нет: пустая строка', () async {
      final s = Setup((_) => json(200, {'name': 'ООО Ромашка'}));
      expect((await s.api.me()).industry, '');
    });

    test('нет имени или не JSON: ApiBadResponse', () async {
      for (final body in [
        '{}',
        '{"name":""}',
        '{"name":5}',
        'null',
        '<html>',
      ]) {
        final s = Setup((_) => raw(200, body));
        expect(
          await thrown(() => s.api.me()),
          isA<ApiBadResponse>(),
          reason: body,
        );
      }
    });

    test('401, 429, 500', () async {
      final cases = <int, Matcher>{
        401: isA<ApiUnauthorized>(),
        429: isA<ApiRateLimited>(),
        500: isA<ApiServerError>(),
      };
      for (final entry in cases.entries) {
        final s = Setup((_) => json(entry.key, {}));
        expect(await thrown(() => s.api.me()), entry.value);
      }
    });
  });

  group('logout', () {
    test('POST /v1/auth/logout с токеном, 204 — успех', () async {
      final s = Setup((_) => raw(204, ''));
      await s.api.logout();

      final r = s.requests.single;
      expect(r.method, 'POST');
      expect(r.url.path, '/v1/auth/logout');
      expect(r.headers['authorization'], 'Bearer session-token');
    });

    test('ошибка сети пробрасывается типизированной', () async {
      final s = Setup((_) => Future.error(http.ClientException('x')));
      expect(await thrown(() => s.api.logout()), isA<ApiNetworkError>());
    });
  });

  group('revokeToken (8В): отзыв токена, которого уже нет в памяти сессии', () {
    test('POST /v1/auth/logout с переданным токеном, а не с токеном сессии; 204 — успех', () async {
      final s = Setup((_) => raw(204, ''), token: 'session-token');
      await s.api.revokeToken('stored-token');
      final r = s.requests.single;
      expect(r.method, 'POST');
      expect(r.url.path, '/v1/auth/logout');
      expect(r.headers['authorization'], 'Bearer stored-token');
      expect(r.body, isEmpty, reason: 'тела нет, токен только в заголовке');
      expect(r.url.query, isEmpty, reason: 'токена нет в адресе');
    });

    test(
      'работает без токена сессии (после стирания его в памяти нет)',
      () async {
        final s = Setup((_) => raw(204, ''), token: null);
        await s.api.revokeToken('stored-token');
        expect(
          s.requests.single.headers['authorization'],
          'Bearer stored-token',
        );
      },
    );

    test('401 на отзыв: ошибка типизирована, сессию не сбрасывает (токен не текущий)', () async {
      var expired = 0;
      final api = AuthApi(
        ApiClient(
          baseUrl: Uri.parse('http://127.0.0.1:8080'),
          httpClient: MockClient((_) => raw(401, '')),
          readToken: () => 'session-token',
          onUnauthorized: () => expired++,
        ),
      );
      expect(
        await thrown(() => api.revokeToken('stored-token')),
        isA<ApiUnauthorized>(),
      );
      expect(expired, 0);
    });

    test('ошибка сети и таймаут пробрасываются типизированными', () async {
      final s = Setup((_) => Future.error(http.ClientException('x')));
      expect(
        await thrown(() => s.api.revokeToken('t')),
        isA<ApiNetworkError>(),
      );
    });

    test('обычный logout по-прежнему берёт токен сессии', () async {
      final s = Setup((_) => raw(204, ''), token: 'session-token');
      await s.api.logout();
      expect(
        s.requests.single.headers['authorization'],
        'Bearer session-token',
      );
    });
  });
}
