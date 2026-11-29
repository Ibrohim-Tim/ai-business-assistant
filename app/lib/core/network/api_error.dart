/// Ошибки обращения к серверу. Тексты ответов, адреса, заголовки и токены в них не попадают:
/// `toString` содержит только имя типа и, где нужно, код состояния.
sealed class ApiException implements Exception {
  const ApiException();
}

/// Ответ, после которого доступ к данным закрыт и экран данных ничего не рисует: сессию или подписку уже перевёл
/// `AuthCubit`, роутер уводит на другой экран. Каждый Cubit данных ловит именно этот тип (а не отдельные ответы), поэтому
/// новый вид такого ответа и новые экраны получают реакцию без правок (проверяет `access_closed_guard_test.dart`).
sealed class ApiAccessClosed extends ApiException {
  const ApiAccessClosed();
}

/// `401`. На защищённом маршруте означает, что токен не действует; на `/v1/auth/activate` —
/// `invalid_code` (причину сервер скрывает намеренно).
final class ApiUnauthorized extends ApiAccessClosed {
  const ApiUnauthorized();

  @override
  String toString() => 'ApiUnauthorized';
}

/// `429`: превышен лимит. [retryAfterSeconds] — заголовок `Retry-After` в секундах, если сервер его прислал целым положительным
/// числом (HTTP-дату и мусор клиент не разбирает: `null`).
final class ApiRateLimited extends ApiException {
  const ApiRateLimited({this.retryAfterSeconds});

  final int? retryAfterSeconds;

  @override
  String toString() => 'ApiRateLimited';
}

/// Прочие `4xx`: `400`, `413` и т. д.
final class ApiRejected extends ApiException {
  const ApiRejected(this.status);

  final int status;

  @override
  String toString() => 'ApiRejected($status)';
}

/// `5xx`.
final class ApiServerError extends ApiException {
  const ApiServerError(this.status);

  final int status;

  @override
  String toString() => 'ApiServerError($status)';
}

/// `3xx`: перенаправления не выполняются никогда (токен ушёл бы по новому адресу).
final class ApiRedirect extends ApiException {
  const ApiRedirect(this.status);

  final int status;

  @override
  String toString() => 'ApiRedirect($status)';
}

/// Нет связи, обрыв, ошибка TLS.
final class ApiNetworkError extends ApiException {
  const ApiNetworkError();

  @override
  String toString() => 'ApiNetworkError';
}

/// Сервер не ответил за отведённое время.
final class ApiTimeout extends ApiException {
  const ApiTimeout();

  @override
  String toString() => 'ApiTimeout';
}

/// Успешный статус, но тело не JSON-объект.
final class ApiBadResponse extends ApiException {
  const ApiBadResponse();

  @override
  String toString() => 'ApiBadResponse';
}

/// `403 {"error":"subscription_inactive"}` на отчёте или ассистенте: подписка истекла или не оформлена. Любой другой `403`
/// остаётся [ApiRejected].
final class ApiSubscriptionInactive extends ApiAccessClosed {
  const ApiSubscriptionInactive();

  @override
  String toString() => 'ApiSubscriptionInactive';
}

/// `503 {"error":"subscription_unavailable"}`: сервер не смог прочитать подписку и закрыл доступ. Подписка не просрочена,
/// её не удалось проверить: это не экран оплаты, а «нет связи» с повтором. Любой другой `503` остаётся [ApiServerError].
final class ApiSubscriptionUnavailable extends ApiAccessClosed {
  const ApiSubscriptionUnavailable();

  @override
  String toString() => 'ApiSubscriptionUnavailable';
}
