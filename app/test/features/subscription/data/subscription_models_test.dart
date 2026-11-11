import 'dart:convert';

import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_client.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/subscription/data/subscription_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Разбор `subscription` и `payment` из `GET /v1/me`: любое поле может не прийти, объект может быть пустым, незнакомый статус
// не роняет разбор и не блокирует интерфейс. Все значения выдуманные.

Future<ClientProfile> meWith(Map<String, Object?> extra) {
  final api = AuthApi(
    ApiClient(
      baseUrl: Uri.parse('http://127.0.0.1:8080'),
      httpClient: MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'name': 'ООО Ромашка',
              'industry': 'Розница',
              ...extra,
            }),
          ),
          200,
        ),
      ),
      readToken: () => 't',
      onUnauthorized: () {},
    ),
  );
  return api.me();
}

void main() {
  group('subscription', () {
    test('active с датой', () async {
      final p = await meWith({
        'subscription': {'status': 'active', 'paid_until': '2026-10-28'},
      });
      expect(p.subscription!.status, SubscriptionStatus.active);
      expect(p.subscription!.paidUntil, CalendarDate(2026, 10, 28));
      expect(p.accessClosed, isFalse);
    });

    test('expired с датой закрывает доступ', () async {
      final p = await meWith({
        'subscription': {'status': 'expired', 'paid_until': '2026-09-01'},
      });
      expect(p.subscription!.status, SubscriptionStatus.expired);
      expect(p.accessClosed, isTrue);
    });

    test('none с paid_until null закрывает доступ', () async {
      final p = await meWith({
        'subscription': {'status': 'none', 'paid_until': null},
      });
      expect(p.subscription!.status, SubscriptionStatus.none);
      expect(p.subscription!.paidUntil, isNull);
      expect(p.accessClosed, isTrue);
    });

    test(
      'поля subscription нет (старый сервер): ничего не блокируется',
      () async {
        final p = await meWith({});
        expect(p.subscription, isNull);
        expect(p.accessClosed, isFalse);
        expect(p.payment, PaymentInfo.empty);
      },
    );

    for (final status in <Object?>[
      'frozen',
      '',
      'ACTIVE',
      'Expired',
      5,
      null,
      true,
      <String>['active'],
    ]) {
      test(
        'незнакомый статус ($status): unknown, не блокирует, разбор не падает',
        () async {
          final p = await meWith({
            'subscription': {'status': status, 'paid_until': '2026-10-28'},
          });
          expect(p.subscription!.status, SubscriptionStatus.unknown);
          expect(p.accessClosed, isFalse);
          expect(p.subscription!.paidUntil, CalendarDate(2026, 10, 28));
        },
      );
    }

    test('поля status нет: unknown', () async {
      final p = await meWith({
        'subscription': {'paid_until': '2026-10-28'},
      });
      expect(p.subscription!.status, SubscriptionStatus.unknown);
      expect(p.accessClosed, isFalse);
    });

    test('пустой объект subscription: unknown без даты', () async {
      final p = await meWith({'subscription': <String, Object?>{}});
      expect(
        p.subscription,
        const SubscriptionInfo(status: SubscriptionStatus.unknown),
      );
      expect(p.accessClosed, isFalse);
    });

    for (final value in <Object?>[
      'active',
      5,
      null,
      true,
      <Object>['active'],
    ]) {
      test('subscription не объект ($value): как будто поля нет', () async {
        final p = await meWith({'subscription': value});
        expect(p.subscription, isNull);
        expect(p.accessClosed, isFalse);
      });
    }

    for (final date in <Object?>[
      '2026-02-30',
      '28.10.2026',
      '2026-10-28T00:00:00Z',
      '',
      20261028,
      true,
      '2026-1-5',
      ' 2026-10-28',
    ]) {
      test(
        'paid_until «$date» не разобралась: даты нет, статус остаётся',
        () async {
          final p = await meWith({
            'subscription': {'status': 'expired', 'paid_until': date},
          });
          expect(p.subscription!.paidUntil, isNull);
          expect(p.subscription!.status, SubscriptionStatus.expired);
        },
      );
    }
  });

  group('payment', () {
    test('все три поля', () async {
      final p = await meWith({
        'payment': {
          'sbp_phone': '+7 900 000-00-00',
          'amount_rub': 15000,
          'support_contact': '@support_example',
        },
      });
      expect(p.payment.sbpPhone, '+7 900 000-00-00');
      expect(p.payment.amountRub, 15000);
      expect(p.payment.supportContact, '@support_example');
      expect(p.payment.isEmpty, isFalse);
    });

    test('каждое поле по отдельности', () async {
      final phone = await meWith({
        'payment': {'sbp_phone': '+7 900 000-00-00'},
      });
      expect(
        (
          phone.payment.sbpPhone,
          phone.payment.amountRub,
          phone.payment.supportContact,
        ),
        ('+7 900 000-00-00', null, null),
      );
      final amount = await meWith({
        'payment': {'amount_rub': 12000},
      });
      expect(
        (
          amount.payment.sbpPhone,
          amount.payment.amountRub,
          amount.payment.supportContact,
        ),
        (null, 12000, null),
      );
      final contact = await meWith({
        'payment': {'support_contact': '@support_example'},
      });
      expect(
        (
          contact.payment.sbpPhone,
          contact.payment.amountRub,
          contact.payment.supportContact,
        ),
        (null, null, '@support_example'),
      );
    });

    test('пустой объект и отсутствие поля: пустой набор', () async {
      expect(
        (await meWith({'payment': <String, Object?>{}})).payment.isEmpty,
        isTrue,
      );
      expect((await meWith({})).payment.isEmpty, isTrue);
    });

    for (final value in <Object?>['x', 5, null, true, <Object>[]]) {
      test('payment не объект ($value): пустой набор', () async {
        expect((await meWith({'payment': value})).payment, PaymentInfo.empty);
      });
    }

    test('значения не того типа и пустые считаются «не пришло»', () async {
      final p = await meWith({
        'payment': {
          'sbp_phone': 79000000000,
          'amount_rub': '15000',
          'support_contact': ['@support_example'],
        },
      });
      expect(p.payment.isEmpty, isTrue);
      final blank = await meWith({
        'payment': {'sbp_phone': '', 'amount_rub': 0, 'support_contact': '   '},
      });
      expect(blank.payment.isEmpty, isTrue);
    });

    for (final amount in <Object?>[0, -1, -15000, 1.5, 'много', null, true]) {
      test('amount_rub $amount не принимается', () async {
        expect(
          (await meWith({
            'payment': {'amount_rub': amount},
          })).payment.amountRub,
          isNull,
        );
      });
    }

    test('целая сумма в виде 15000.0 принимается как 15000', () async {
      final p = await meWith({
        'payment': {'amount_rub': 15000.0},
      });
      expect(p.payment.amountRub, 15000);
    });

    test('пробелы вокруг строк обрезаются, внутри остаются', () async {
      final p = await meWith({
        'payment': {
          'sbp_phone': '  +7 900 000-00-00 ',
          'support_contact':
              ' Telegram: @support_example, почта: help@example.org\n',
        },
      });
      expect(p.payment.sbpPhone, '+7 900 000-00-00');
      expect(
        p.payment.supportContact,
        'Telegram: @support_example, почта: help@example.org',
      );
    });

    test('лишние поля в payment и в корне игнорируются', () async {
      final p = await meWith({
        'payment': {'sbp_phone': '+7 900 000-00-00', 'card': '0000'},
        'client_id': 'x',
      });
      expect(p.payment, const PaymentInfo(sbpPhone: '+7 900 000-00-00'));
    });
  });

  group('PaymentInfo.isEmpty', () {
    test('пуст только набор без всех трёх значений', () {
      expect(PaymentInfo.empty.isEmpty, isTrue);
      expect(const PaymentInfo(sbpPhone: '1').isEmpty, isFalse);
      expect(const PaymentInfo(amountRub: 1).isEmpty, isFalse);
      expect(const PaymentInfo(supportContact: 'x').isEmpty, isFalse);
    });
  });

  group('профиль', () {
    test('имя и сфера разбираются как раньше', () async {
      final p = await meWith({});
      expect((p.name, p.industry), ('ООО Ромашка', 'Розница'));
    });

    test('равенство учитывает подписку и реквизиты', () {
      const a = ClientProfile(name: 'А', industry: 'Б');
      expect(a, const ClientProfile(name: 'А', industry: 'Б'));
      expect(
        a,
        isNot(
          const ClientProfile(
            name: 'А',
            industry: 'Б',
            subscription: SubscriptionInfo(status: SubscriptionStatus.active),
          ),
        ),
      );
      expect(
        a,
        isNot(
          const ClientProfile(
            name: 'А',
            industry: 'Б',
            payment: PaymentInfo(sbpPhone: '1'),
          ),
        ),
      );
    });

    test(
      'withSubscriptionStatus меняет статус и сохраняет дату, реквизиты и имя',
      () {
        final p = ClientProfile(
          name: 'А',
          industry: 'Б',
          subscription: SubscriptionInfo(
            status: SubscriptionStatus.active,
            paidUntil: CalendarDate(2026, 10, 28),
          ),
          payment: const PaymentInfo(amountRub: 5),
        );
        final q = p.withSubscriptionStatus(SubscriptionStatus.expired);
        expect(
          q.subscription,
          SubscriptionInfo(
            status: SubscriptionStatus.expired,
            paidUntil: CalendarDate(2026, 10, 28),
          ),
        );
        expect(
          (q.name, q.industry, q.payment),
          ('А', 'Б', const PaymentInfo(amountRub: 5)),
        );
        final bare = const ClientProfile(
          name: 'А',
          industry: 'Б',
        ).withSubscriptionStatus(SubscriptionStatus.expired);
        expect(
          bare.subscription,
          const SubscriptionInfo(status: SubscriptionStatus.expired),
        );
      },
    );

    test('closesAccess: только expired и none', () {
      expect(
        {for (final s in SubscriptionStatus.values) s: s.closesAccess},
        {
          SubscriptionStatus.active: false,
          SubscriptionStatus.expired: true,
          SubscriptionStatus.none: true,
          SubscriptionStatus.unknown: false,
        },
      );
    });
  });
}
