import '../bloc/overview_state.dart';

const String insightTitle = 'Главное сегодня';
const String balanceTitle = 'Остаток денег';

/// Пустое состояние обеих секций: сервер данных ещё не получил. Здесь никогда не показывается «0 ₽».
const String noDataText = 'Данных ещё нет, синхронизация не прошла';

const String retryLabel = 'Повторить';

/// Подпись свежести: дата данных, а не время обновления.
String freshnessText(String date) => 'Данные на $date';

/// Понятный текст ошибки секции. Текстов ответа сервера в нём нет.
String failureText(SectionFailure failure) => switch (failure) {
  SectionFailure.network =>
    'Нет связи с сервером. Проверьте интернет и повторите.',
  SectionFailure.timeout => 'Сервер не ответил вовремя. Повторите.',
  SectionFailure.server => 'Сервер временно недоступен. Повторите чуть позже.',
  SectionFailure.badResponse => 'Сервер прислал непонятный ответ. Повторите позже, а если не помогает, сообщите в поддержку.',
  SectionFailure.rateLimited =>
    'Слишком много запросов подсказки. Попробуйте через некоторое время.',
  SectionFailure.unexpected => 'Что-то пошло не так. Повторите.',
};

/// «Повторить» не показывается, когда повтор сейчас бесполезен: квота карточки исчерпана.
bool canRetry(SectionFailure failure) => failure != SectionFailure.rateLimited;

String staleText(SectionFailure failure) =>
    'Не удалось обновить. ${failureText(failure)}';
