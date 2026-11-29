import '../bloc/chat_state.dart';

/// Текст ошибки под вопросом. Текстов ответа сервера в нём нет. [retryAfterSeconds] — `Retry-After` при `429`.
String chatFailureText(ChatFailure failure, {int? retryAfterSeconds}) =>
    switch (failure) {
      ChatFailure.network =>
        'Нет связи с сервером. Проверьте интернет и повторите.',
      ChatFailure.timeout => 'Сервер не ответил вовремя. Повторите.',
      ChatFailure.server => 'Сервер временно недоступен. Повторите чуть позже.',
      ChatFailure.rateLimited =>
        'Слишком много вопросов. ${_whenToRetry(retryAfterSeconds)}',
      ChatFailure.rejected =>
        'Не получилось отправить вопрос. Выберите вопрос из списка.',
    };

/// «Попробуйте через 12 мин.»: минуты вверх до целых; от часа — часы. Срока нет — «чуть позже».
String _whenToRetry(int? seconds) {
  if (seconds == null || seconds <= 0) return 'Попробуйте чуть позже.';
  final minutes = (seconds + 59) ~/ 60;
  if (minutes < 60) return 'Попробуйте через $minutes мин.';
  return 'Попробуйте через ${(minutes + 59) ~/ 60} ч.';
}
