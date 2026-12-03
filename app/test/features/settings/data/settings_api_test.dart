import 'dart:convert';

import 'package:app/core/network/api_client.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/settings/data/settings_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Настройки на сервере: согласие на облако и срок оплаты через настоящий ApiClient (сервер подменён).

class Setup {
  Setup(this.response) {
    api = SettingsApi(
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
  late final SettingsApi api;
}

http.Response json(int status, Object body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

const consentBody = {
  'cloud_llm': {
    'given': false,
    'text_version': '',
    'required_version': cloudConsentTextVersion,
    'changed_at': null,
  },
};

void main() {
  group('чтение согласия', () {
    test('GET /v1/me/consents разбирает состояние', () async {
      final s = Setup((_) => json(200, consentBody));
      final c = await s.api.loadCloudConsent();
      expect(c.given, isFalse);
      expect(c.requiredVersion, cloudConsentTextVersion);
      expect(c.textMatchesApp, isTrue);
      expect(s.requests.single.method, 'GET');
      expect(s.requests.single.url.path, '/v1/me/consents');
      expect(
        s.requests.single.headers['authorization'],
        'Bearer session-token',
      );
    });

    test(
      'другая версия текста на сервере: приложение его не показывало',
      () async {
        final s = Setup(
          (_) => json(200, {
            'cloud_llm': {'given': true, 'required_version': 'новая'},
          }),
        );
        final c = await s.api.loadCloudConsent();
        expect(c.textMatchesApp, isFalse);
      },
    );

    test('повреждённый ответ — ApiBadResponse', () async {
      for (final body in <Object>[
        <String, Object?>{},
        {'cloud_llm': 'да'},
        {
          'cloud_llm': {'given': 'да', 'required_version': 'x'},
        },
        {
          'cloud_llm': {'given': true},
        },
        {
          'cloud_llm': {'given': true, 'required_version': ''},
        },
      ]) {
        final s = Setup((_) => json(200, body));
        await expectLater(
          s.api.loadCloudConsent(),
          throwsA(isA<ApiBadResponse>()),
          reason: '$body',
        );
      }
    });
  });

  group('дать и отозвать согласие', () {
    test('согласие уходит с версией показанного текста', () async {
      final s = Setup(
        (_) => json(200, {
          'given': true,
          'required_version': cloudConsentTextVersion,
        }),
      );
      final c = await s.api.setCloudConsent(given: true);
      expect(c.given, isTrue);
      final r = s.requests.single;
      expect(r.method, 'PUT');
      expect(r.url.path, '/v1/me/consents/cloud_llm');
      expect(jsonDecode(r.body), {
        'given': true,
        'text_version': cloudConsentTextVersion,
      });
    });

    test('отзыв уходит без версии', () async {
      final s = Setup(
        (_) => json(200, {
          'given': false,
          'required_version': cloudConsentTextVersion,
        }),
      );
      await s.api.setCloudConsent(given: false);
      expect(jsonDecode(s.requests.single.body), {'given': false});
    });

    test('409 — ConsentVersionMismatch, прочие отказы без изменений', () async {
      final mismatch = Setup((_) => json(409, {'error': 'version_mismatch'}));
      await expectLater(
        mismatch.api.setCloudConsent(given: true),
        throwsA(isA<ConsentVersionMismatch>()),
      );
      final bad = Setup((_) => json(400, {'error': 'invalid_request'}));
      await expectLater(
        bad.api.setCloudConsent(given: true),
        throwsA(isA<ApiRejected>()),
      );
      final server = Setup((_) => json(500, {'error': 'internal_error'}));
      await expectLater(
        server.api.setCloudConsent(given: true),
        throwsA(isA<ApiServerError>()),
      );
    });
  });

  group('ClientSettings из /me', () {
    test('нет поля или мусор — 14 и 14', () {
      for (final raw in <Object?>[
        null,
        'x',
        5,
        <Object>[],
        <String, Object?>{},
      ]) {
        final s = ClientSettings.fromJson(raw);
        expect(s.paymentTermSuppliersDays, 14, reason: '$raw');
        expect(s.paymentTermCustomersDays, 14, reason: '$raw');
      }
    });

    test('значения читаются, вне границ и не число — 14', () {
      final ok = ClientSettings.fromJson({
        'payment_term_suppliers_days': 0,
        'payment_term_customers_days': 365,
      });
      expect(
        (ok.paymentTermSuppliersDays, ok.paymentTermCustomersDays),
        (0, 365),
      );
      final bad = ClientSettings.fromJson({
        'payment_term_suppliers_days': -1,
        'payment_term_customers_days': 366,
      });
      expect(
        (bad.paymentTermSuppliersDays, bad.paymentTermCustomersDays),
        (14, 14),
      );
      final typed = ClientSettings.fromJson({
        'payment_term_suppliers_days': '30',
        'payment_term_customers_days': 7.5,
      });
      expect(
        (typed.paymentTermSuppliersDays, typed.paymentTermCustomersDays),
        (14, 14),
      );
    });
  });
}
