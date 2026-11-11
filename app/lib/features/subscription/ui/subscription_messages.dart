import '../../../core/format/calendar_date.dart';
import '../../../core/format/money.dart';
import '../../auth/bloc/auth_state.dart';
import '../../auth/ui/auth_messages.dart' show unavailableText;
import '../data/subscription_models.dart';

// Тексты экрана «Оплата истекла» (макет 11) и блока подписки в «Ещё» (макет 18). Слова макета не менялись; варианты
// фраз для случаев, когда часть реквизитов не пришла, собраны из тех же слов макета (пропущенная часть просто не
// выводится). Тест `subscription_messages_test.dart` держит список слов.

const String expiredTitle = 'Оплата истекла';
const String expiredSubtitle =
    'Доступ к отчётам закрыт, пока оплата не подтверждена.';
const String checkPaymentLabel = 'Проверить оплату';

/// Шаг 2 макета.
const String confirmStepText =
    'Нажмите «Проверить оплату». Доступ вернётся сразу после подтверждения.';

/// Подпись над контактом поддержки (в макете это текст второй кнопки; открыть контакт приложению нечем, поэтому контакт
/// выводится выделяемым текстом).
const String supportCaption = 'Написать в поддержку';

/// Единственное, что показывается в карточке, когда нет ни суммы, ни номера для СБП.
const String contactSupportText = 'Свяжитесь с поддержкой.';

/// Итог проверки оплаты, когда подписка всё ещё не действует.
const String notConfirmedText = 'Оплата пока не подтверждена.';

/// Шаг 1 макета «Переведите [сумма] ₽ по СБП на номер [номер для СБП].»; часть без значения пропускается; `null`, если нет
/// ни суммы, ни номера. Сумма с рублём и неразрывными пробелами, как в отчётах (`formatKopecks`).
String? transferStepText(PaymentInfo payment) {
  final amount = payment.amountRub == null
      ? null
      : formatKopecks(payment.amountRub! * 100);
  final phone = payment.sbpPhone;
  if (amount == null && phone == null) return null;
  return 'Переведите${amount == null ? '' : ' $amount'} по СБП'
      '${phone == null ? '' : ' на номер $phone'}.';
}

/// Шаги карточки по порядку; при пустом [transferStepText] карточка состоит из одной фразы [contactSupportText].
List<String> expiredSteps(PaymentInfo payment) {
  final transfer = transferStepText(payment);
  return transfer == null
      ? const [contactSupportText]
      : [transfer, confirmStepText];
}

/// Текст под кнопкой после проверки; `null`, если сообщать нечего.
String? paymentNoticeText(PaymentCheckNotice? notice) => switch (notice) {
  null => null,
  PaymentCheckNotice.notConfirmed => notConfirmedText,
  PaymentCheckNotice.network => unavailableText(UnavailableReason.network),
  PaymentCheckNotice.server => unavailableText(UnavailableReason.server),
};

// --- «Ещё»

const String subscriptionLabel = 'Подписка';
const String subscriptionActiveText = 'Активна';
const String subscriptionExpiredText = 'Истекла';
const String subscriptionNoDataText = 'Нет данных';
const String supportLabel = 'Поддержка';

/// Статус подписки для плашки; незнакомый статус и «не оформлена» — «Нет данных».
String subscriptionStatusText(SubscriptionStatus status) => switch (status) {
  SubscriptionStatus.active => subscriptionActiveText,
  SubscriptionStatus.expired => subscriptionExpiredText,
  SubscriptionStatus.none ||
  SubscriptionStatus.unknown => subscriptionNoDataText,
};

/// «Следующая оплата до 28 октября 2026» (макет 18); только у активной подписки и с датой.
String? nextPaymentText(SubscriptionInfo subscription) {
  final date = subscription.paidUntil;
  if (subscription.status != SubscriptionStatus.active || date == null) {
    return null;
  }
  return 'Следующая оплата до ${formatLongDate(date)}';
}

/// «Оплата по СБП: номер» и сумма, если пришли; `null`, если нет ни того ни другого.
String? paymentLineText(PaymentInfo payment) {
  final amount = payment.amountRub == null
      ? null
      : formatKopecks(payment.amountRub! * 100);
  final phone = payment.sbpPhone;
  if (phone != null) {
    return 'Оплата по СБП: $phone${amount == null ? '' : ', $amount'}';
  }
  return amount == null ? null : 'Сумма оплаты: $amount';
}
