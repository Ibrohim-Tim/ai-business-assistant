import '../../../core/network/api_client.dart';
import 'deadlines_models.dart';

const String deadlinesPath = '/v1/reports/deadlines';

/// Вызов для экрана «Сроки». Ошибки — [ApiException] из [ApiClient]; у отчёта квоты запросов нет.
class DeadlinesApi {
  DeadlinesApi(this._client);

  final ApiClient _client;

  Future<DeadlinesReport> deadlines() async =>
      DeadlinesReport.fromJson(await _client.getJson(deadlinesPath));
}
