import '../bloc/auth_cubit.dart' show ActivationOutcome;
import '../bloc/auth_state.dart';

/// Метка поля кода для чтения с экрана (на экране не показывается).
const String codeFieldLabel = 'Код активации';

/// Строка под кнопкой «Войти».
const String codeFooterNote =
    'Дальше на этом телефоне вход будет по Face ID или код-паролю';

/// Тексты пояснений на экране кода.
String noticeText(AuthNotice notice) => switch (notice) {
  AuthNotice.sessionExpired => 'Сессия закончилась, введите новый код',
  AuthNotice.signedOutServerUnconfirmed =>
    'Вы вышли на этом устройстве. Сервер не ответил, поэтому доступ мог '
        'остаться открытым: при необходимости сообщите в поддержку.',
  AuthNotice.signedOutTokenNotWiped =>
    'Вы вышли, но стереть данные входа на этом устройстве не удалось. '
        'Сообщите в поддержку.',
};

String unavailableText(UnavailableReason reason) => switch (reason) {
  UnavailableReason.network =>
    'Нет связи с сервером. Проверьте интернет и повторите.',
  UnavailableReason.server =>
    'Сервер временно недоступен. Повторите чуть позже.',
  UnavailableReason.storage =>
    'Не удалось получить доступ к защищённому хранилищу телефона. Повторите.',
};

/// Текст ошибки под полем кода; для успешной активации ошибки нет.
String? activationErrorText(ActivationOutcome outcome) => switch (outcome) {
  ActivationOutcome.success => null,
  ActivationOutcome.invalidCode =>
    'Код не подошёл. Проверьте код или запросите новый у поддержки',
  ActivationOutcome.rateLimited =>
    'Слишком много попыток, попробуйте через 15 минут',
  ActivationOutcome.networkError => 'Нет связи с сервером',
  ActivationOutcome.timeout =>
    'Сервер не ответил. Если код не подойдёт, запросите новый',
  ActivationOutcome.serverError =>
    'Сервер временно недоступен, код не потрачен, попробуйте ещё раз',
  ActivationOutcome.passcodeNotSet =>
    'Установите код-пароль на телефоне и попробуйте снова',
  ActivationOutcome.storageFailed =>
    'Не удалось сохранить вход на телефоне. Код потрачен, запросите новый',
  ActivationOutcome.unexpected => 'Что-то пошло не так',
};

/// Очищается ли поле после попытки. Очищаем, когда повторять с тем же кодом бессмысленно (неверный, потраченный,
/// лимит) или вход выполнен; оставляем, когда код мог не дойти до сервера или проблема не в коде.
bool clearsCodeField(ActivationOutcome outcome) => switch (outcome) {
  ActivationOutcome.success ||
  ActivationOutcome.invalidCode ||
  ActivationOutcome.rateLimited ||
  ActivationOutcome.storageFailed => true,
  ActivationOutcome.networkError ||
  ActivationOutcome.timeout ||
  ActivationOutcome.serverError ||
  ActivationOutcome.passcodeNotSet ||
  ActivationOutcome.unexpected => false,
};
