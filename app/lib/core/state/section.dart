import 'package:equatable/equatable.dart';

import '../network/api_error.dart';

/// Почему секция не загрузилась. Тексты ошибок сервера и адреса сюда не попадают.
enum SectionFailure {
  /// Запрос не дошёл: нет сети, обрыв, ошибка TLS.
  network,

  /// Сервер не ответил вовремя.
  timeout,

  /// `5xx` и прочие отказы сервера (`4xx` кроме `401`, `3xx`).
  server,

  /// Квота карточки исчерпана (`429`). Бывает только у карточки: у баланса квоты нет.
  rateLimited,

  /// Сервер ответил `200`, но тело не разобралось или противоречит контракту.
  badResponse,

  /// Непредвиденный сбой на стороне приложения.
  unexpected,
}

/// Одна секция экрана: свои данные, своя ошибка, свой признак загрузки.
///
/// Секции независимы: сбой карточки не прячет баланс и наоборот. Последнее удачное значение
/// остаётся в [data], пока идёт обновление или если обновление не удалось (дата данных `as_of` в нём
/// сохраняется, поэтому устаревшее не выдаётся за свежее).
class Section<T> extends Equatable {
  const Section({this.data, this.failure, this.loading = false});

  /// Первая загрузка ещё не завершилась.
  const Section.loading() : data = null, failure = null, loading = true;

  final T? data;
  final SectionFailure? failure;
  final bool loading;

  /// Нет данных, нет ошибки и ничего не грузится. Так остаётся секция после `401`: сессия закончена,
  /// роутер уводит на экран кода, а экран ничего не рисует.
  bool get isIdle => data == null && failure == null && !loading;

  Section<T> started() => Section(data: data, loading: true);
  Section<T> loaded(T value) => Section(data: value);
  Section<T> failed(SectionFailure reason) =>
      Section(data: data, failure: reason);
  Section<T> stopped() => Section(data: data);

  @override
  List<Object?> get props => [data, failure, loading];
}

/// Тип ошибки без текстов ответа. [hasQuota]: `429` значим только для секции с квотой (карточка «Обзора»); у отчётов квоты
/// нет, и `429` там считается обычным отказом сервера.
SectionFailure classifyFailure(Object error, {required bool hasQuota}) =>
    switch (error) {
      ApiNetworkError() => SectionFailure.network,
      ApiTimeout() => SectionFailure.timeout,
      ApiRateLimited() when hasQuota => SectionFailure.rateLimited,
      ApiRateLimited() ||
      ApiServerError() ||
      ApiRejected() ||
      ApiRedirect() => SectionFailure.server,
      ApiBadResponse() => SectionFailure.badResponse,
      _ => SectionFailure.unexpected,
    };
