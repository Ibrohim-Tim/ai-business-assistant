import '../../../app/brand.dart' show appName;
import '../../../core/storage/settings_store.dart';
import '../../auth/domain/auto_lock.dart';

// Тексты раздела «Безопасность» (и соседних разделов по мере появления).

const String changePinTitle = 'Код доступа';
const String changePinValue = 'Сменить';

const String faceIdTitle = 'Face ID';
const String faceIdUnavailableNote =
    'Face ID не настроен на этом телефоне. Включите его в настройках iPhone.';
const String faceIdNotConfirmedText =
    'Face ID не включён: проверка не прошла. Попробуйте ещё раз.';

const String hideAmountsNote =
    'Суммы на экранах и в чате заменяются на «•••», в напоминаниях их нет.';

const String autoLockTitle = 'Автоблокировка';
const String autoLockSheetNote =
    'Через сколько после ухода из приложения снова нужен код.';

const String securitySaveFailedText =
    'Не удалось записать настройку на телефоне. Прежнее значение осталось.';

String autoLockLabel(AutoLock v) => switch (v) {
  AutoLock.immediately => 'Сразу',
  AutoLock.oneMinute => 'Через 1 минуту',
  AutoLock.fiveMinutes => 'Через 5 минут',
  AutoLock.fifteenMinutes => 'Через 15 минут',
};

// Смена кода.
const String changePinCurrentTitle = 'Введите текущий код';
const String changePinCurrentHint =
    'Чтобы сменить код, сначала подтвердите прежний.';
const String changePinNewTitle = 'Новый код';
const String changePinNewHint =
    'Пять цифр. Простые коды, например 12345 или 00000, не принимаются.';
const String changePinRepeatTitle = 'Повторите новый код';
const String changePinRepeatHint = 'Введите новый код ещё раз.';
const String changePinCancel = 'Отмена';
const String changePinDone = 'Код изменён';
const String changePinCancelSemantics = 'Отмена, закрыть смену кода';

// Раздел «Данные»: облачная обработка.
const String cloudOffNote = 'Выключено: вопросы понимаются по ключевым словам.';
const String cloudLoadingNote = 'Загрузка…';
const String cloudUnavailableNote = 'Недоступно в этой сборке.';
const String cloudFailedValue = 'Не загрузилось, повторить';
const String cloudSheetTitle = 'Включить облачную обработку?';
const String cloudDraftNote = 'Текст на проверке до договора с Яндексом.';
const String cloudSheetBody =
    'Я согласен на отправку данных в облако Яндекса, чтобы $appName понимала свободные вопросы и формулировала ответы.\n\n'
    'В режиме планирования (planner) $appName может отправить текст вопроса, до двух предыдущих вопросов, предыдущий план и список доступных действий. '
    'В расширенном режиме (full) $appName может также передать результаты расчётов, нужные для пояснения, включая суммы, даты и названия статей. '
    'В результатах расчётов имена контрагентов заменяются метками, а названия статей передаются как записаны. '
    'Текст ваших вопросов передаётся без такой замены.\n\n'
    'Для формулировок на «Обзоре» и в ответах ассистента по отчётам $appName отправляет только смысл и шаблон с подстановочными метками. '
    'Без согласия $appName отвечает по ключевым словам, готовым вопросам и шаблонам. '
    'Настройка действует для всей компании на всех её устройствах. '
    'Облачную обработку можно в любой момент отключить в настройках или на экране оплаты.';
const String cloudRevoke = 'Отозвать согласие';
const String cloudRevokeFailedText =
    'Не удалось отозвать согласие. Проверьте связь и повторите.';
const String cloudConsentOn = 'Согласие на облако дано.';
const String cloudConsentOff = 'Согласие на облако отключено.';
const String cloudAgree = 'Согласен, включить';
const String cloudCancel = 'Отмена';
const String cloudSaveFailedText =
    'Не удалось сохранить согласие. Проверьте связь и повторите.';
const String cloudTextChangedText =
    'Текст согласия изменился. Обновите приложение, чтобы его прочитать.';

// Раздел «Аккаунт»: поддержка.
const String supportTitle = 'Поддержка';
const String supportNoContact = 'не указана';
const String supportSheetNoContact = 'Контакт поддержки пока не указан.';

// Раздел «Уведомления»: напоминания о сроках.
const String remindersTitle = 'Напоминания о сроках';
const String remindersSheetNote =
    'Напоминание придёт в 10:00 по Москве. Без «Скрывать суммы» в нём есть сумма срока, с ним — только дата.';
const String remindersDeniedText =
    'Уведомления запрещены. Разрешите их для приложения в настройках iPhone.';
const String remindersUnavailableText =
    'Напоминания недоступны на этом устройстве.';

String reminderLabel(ReminderChoice v) => switch (v) {
  ReminderChoice.off => 'Выключены',
  ReminderChoice.oneDay => 'За 1 день',
  ReminderChoice.threeDays => 'За 3 дня',
  ReminderChoice.sevenDays => 'За 7 дней',
};

// Раздел «Данные»: сортировка списков и срок оплаты по умолчанию.
const String listSortTitle = 'Сортировка списков';
const String termSuppliersTitle = 'Срок оплаты: поставщики';
const String termCustomersTitle = 'Срок оплаты: покупатели';
const String termSheetNote =
    'Нужен там, где срок оплаты по договору неизвестен: по нему считается просрочка долга. Срок можно задать и для одного контрагента.';
const String termSaveFailedText =
    'Не удалось сохранить срок оплаты. Проверьте связь и повторите.';
const String termUnavailableText = 'Срок оплаты недоступен в этой сборке.';

String listSortLabel(ListSortChoice v) => switch (v) {
  ListSortChoice.amount => 'По сумме',
  ListSortChoice.date => 'По дате',
  ListSortChoice.name => 'По имени',
};

/// «1 день», «2 дня», «5 дней», «21 день».
String termDaysLabel(int n) {
  final mod100 = n.abs() % 100;
  final mod10 = n.abs() % 10;
  final word = (mod100 >= 11 && mod100 <= 14)
      ? 'дней'
      : mod10 == 1
      ? 'день'
      : (mod10 >= 2 && mod10 <= 4)
      ? 'дня'
      : 'дней';
  return '$n $word';
}

const List<int> termChoices = [0, 7, 14, 30, 45, 60, 90, 120];
