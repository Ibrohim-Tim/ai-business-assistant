import '../bloc/auth_state.dart';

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
