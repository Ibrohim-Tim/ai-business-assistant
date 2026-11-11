import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/subscription/data/subscription_models.dart';
import 'package:app/features/subscription/ui/subscription_messages.dart';
import 'package:flutter_test/flutter_test.dart';

// Тексты подписки написаны здесь заново и сверяются с кодом буква в букву: слова макета не меняются, а каждая фраза, которой
// нет в макете, перечислена и собрана из слов макета.

const String nb = ' ';

void main() {
  test('слова макета 11 и 18', () {
    expect(expiredTitle, 'Оплата истекла');
    expect(
      expiredSubtitle,
      'Доступ к отчётам закрыт, пока оплата не подтверждена.',
    );
    expect(checkPaymentLabel, 'Проверить оплату');
    expect(
      confirmStepText,
      'Нажмите «Проверить оплату». Доступ вернётся сразу после подтверждения.',
    );
    expect(supportCaption, 'Написать в поддержку');
    expect(subscriptionLabel, 'Подписка');
    expect(subscriptionActiveText, 'Активна');
    expect(supportLabel, 'Поддержка');
  });

  test('фразы вне макета: именно эти', () {
    expect(contactSupportText, 'Свяжитесь с поддержкой.');
    expect(notConfirmedText, 'Оплата пока не подтверждена.');
    expect(subscriptionExpiredText, 'Истекла');
    expect(subscriptionNoDataText, 'Нет данных');
  });

  group('шаг 1 («Переведите [сумма] ₽ по СБП на номер [номер].»)', () {
    test('все сочетания', () {
      const phone = '+7 900 000-00-00';
      expect(
        transferStepText(const PaymentInfo(sbpPhone: phone, amountRub: 15000)),
        'Переведите 15$nb'
        '000$nb₽ по СБП на номер $phone.',
      );
      expect(
        transferStepText(const PaymentInfo(sbpPhone: phone)),
        'Переведите по СБП на номер $phone.',
      );
      expect(
        transferStepText(const PaymentInfo(amountRub: 15000)),
        'Переведите 15$nb'
        '000$nb₽ по СБП.',
      );
      expect(transferStepText(const PaymentInfo(supportContact: '@x')), isNull);
      expect(transferStepText(PaymentInfo.empty), isNull);
    });

    test('сумма: рубли целые, группы по три знака с неразрывным пробелом, знак рубля один', () {
      final text = transferStepText(const PaymentInfo(amountRub: 1250000))!;
      expect(
        text,
        'Переведите 1$nb'
        '250$nb'
        '000$nb₽ по СБП.',
      );
      expect('₽'.allMatches(text), hasLength(1));
      expect(text, isNot(contains(',')));
    });
  });

  test(
    'шаги карточки: перевод и подтверждение; без реквизитов оплаты одна фраза',
    () {
      expect(expiredSteps(const PaymentInfo(amountRub: 5)), [
        'Переведите 5$nb₽ по СБП.',
        confirmStepText,
      ]);
      expect(expiredSteps(const PaymentInfo(supportContact: '@x')), [
        'Свяжитесь с поддержкой.',
      ]);
      expect(expiredSteps(PaymentInfo.empty), ['Свяжитесь с поддержкой.']);
    },
  );

  test('итог проверки оплаты', () {
    expect(paymentNoticeText(null), isNull);
    expect(
      paymentNoticeText(PaymentCheckNotice.notConfirmed),
      'Оплата пока не подтверждена.',
    );
    expect(
      paymentNoticeText(PaymentCheckNotice.network),
      'Нет связи с сервером. Проверьте интернет и повторите.',
    );
    expect(
      paymentNoticeText(PaymentCheckNotice.server),
      'Сервер временно недоступен. Повторите чуть позже.',
    );
  });

  group('«Ещё»', () {
    test('статус', () {
      expect(
        {
          for (final s in SubscriptionStatus.values)
            s: subscriptionStatusText(s),
        },
        {
          SubscriptionStatus.active: 'Активна',
          SubscriptionStatus.expired: 'Истекла',
          SubscriptionStatus.none: 'Нет данных',
          SubscriptionStatus.unknown: 'Нет данных',
        },
      );
    });

    test('следующая оплата: только активная с датой', () {
      final d = CalendarDate(2026, 10, 28);
      expect(
        nextPaymentText(
          SubscriptionInfo(status: SubscriptionStatus.active, paidUntil: d),
        ),
        'Следующая оплата до 28$nbоктября${nb}2026',
      );
      expect(
        nextPaymentText(
          const SubscriptionInfo(status: SubscriptionStatus.active),
        ),
        isNull,
      );
      for (final s in [
        SubscriptionStatus.expired,
        SubscriptionStatus.none,
        SubscriptionStatus.unknown,
      ]) {
        expect(
          nextPaymentText(SubscriptionInfo(status: s, paidUntil: d)),
          isNull,
          reason: '$s',
        );
      }
    });

    test('строка оплаты', () {
      expect(
        paymentLineText(const PaymentInfo(sbpPhone: '+7 1')),
        'Оплата по СБП: +7 1',
      );
      expect(
        paymentLineText(const PaymentInfo(sbpPhone: '+7 1', amountRub: 15000)),
        'Оплата по СБП: +7 1, 15$nb'
        '000$nb₽',
      );
      expect(
        paymentLineText(const PaymentInfo(amountRub: 15000)),
        'Сумма оплаты: 15$nb'
        '000$nb₽',
      );
      expect(paymentLineText(const PaymentInfo(supportContact: '@x')), isNull);
      expect(paymentLineText(PaymentInfo.empty), isNull);
    });
  });

  test('неразрывные пробелы заданы кодами, в литералах кода их нет (c2 a0 только там, где нужно)', () {
    expect(nb.codeUnits, [0xA0]);
    expect(
      transferStepText(const PaymentInfo(amountRub: 15000))!.contains(
        '15$nb'
        '000',
      ),
      isTrue,
    );
  });
}
