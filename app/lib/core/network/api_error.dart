/// Ошибки обращения к серверу. Тексты ответов, адреса, заголовки и токены в них не попадают:
/// `toString` содержит только имя типа и, где нужно, код состояния.
sealed class ApiException implements Exception {
  const ApiException();
}

/// `401`. На защищённом маршруте означает, что токен не действует; на `/v1/auth/activate` —
/// `invalid_code` (причину сервер скрывает намеренно).
final class ApiUnauthorized extends ApiException {
  const ApiUnauthorized();

  @override
  String toString() => 'ApiUnauthorized';
}

/// `429`: превышен лимит.
final class ApiRateLimited extends ApiException {
  const ApiRateLimited();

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
