import '../bloc/auth_cubit.dart' show ActivationOutcome;
import '../bloc/auth_state.dart';

/// Метка поля кода для чтения с экрана (на экране не показывается).
const String codeFieldLabel = 'Код активации';

/// Строка под кнопкой «Войти».
const String codeFooterNote =
    'Дальше вы придумаете код для входа в приложение на этом телефоне';

/// Тексты пояснений на экране кода.
String noticeText(AuthNotice notice) => switch (notice) {
  AuthNotice.sessionExpired => 'Сессия закончилась, введите новый код',
  AuthNotice.signedOutServerUnconfirmed =>
    'Вы вышли на этом устройстве. Сервер не ответил, поэтому доступ мог '
        'остаться открытым: при необходимости сообщите в поддержку.',
  AuthNotice.signedOutTokenNotWiped =>
    'Вы вышли, но стереть данные входа на этом устройстве не удалось. '
        'Сообщите в поддержку.',
  AuthNotice.pinAttemptsExhausted =>
    'Слишком много неверных вводов кода. Данные на этом телефоне стёрты, '
        'введите новый код активации.',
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
  ActivationOutcome.unexpected => false,
};

// ---- Свой код входа ----

/// Заголовки и пояснения экранов своего кода.
const String pinCreateTitle = 'Придумайте код';
const String pinCreateHint =
    'Пять цифр. Код нужен, чтобы входить в приложение на этом телефоне.';
const String pinConfirmTitle = 'Повторите код';
const String pinConfirmHint = 'Введите тот же код ещё раз.';
const String pinEnterTitle = 'Введите код';

/// Ошибки ввода кода.
const String pinTooSimpleText = 'Слишком простой код';
const String pinMismatchText = 'Коды не совпали';
const String pinWrongText = 'Неверный код';
const String pinStorageErrorText =
    'Не удалось записать данные на телефоне. Повторите.';

/// Пауза после пятого неверного ввода: сколько секунд осталось.
String pinPauseText(int seconds) =>
    'Слишком много неверных вводов. Повторите через $seconds с.';

/// Предупреждение после пятого неверного ввода: сколько вводов осталось до стирания данных.
String pinWipeWarningText(int left) => left == 1
    ? 'Остался 1 ввод. После него данные на этом телефоне будут стёрты.'
    : 'Осталось вводов: $left. После них данные на этом телефоне будут стёрты.';

/// «Забыли код?»
const String pinForgotLabel = 'Забыли код?';
const String pinForgotTitle = 'Забыли код?';
const String pinForgotBody =
    'Данные на этом телефоне будут стёрты, потребуется новый код активации.';
const String pinForgotCancel = 'Отмена';
const String pinForgotConfirm = 'Стереть данные';

/// Предложение Face ID.
const String faceIdOfferTitle = 'Включить Face ID?';
const String faceIdOfferBody =
    'Вход станет быстрее: приложение откроется по лицу. Код останется запасным способом.';
const String faceIdOfferEnable = 'Включить Face ID';
const String faceIdOfferLater = 'Не сейчас';
const String faceIdOfferFailed =
    'Face ID не включён: проверка не прошла. Можно попробовать ещё раз или продолжить с кодом.';
