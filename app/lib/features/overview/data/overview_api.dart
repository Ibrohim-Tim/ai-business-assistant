import '../../../core/network/api_client.dart';
import 'highlights_models.dart';
import 'overview_models.dart';

const String dailyInsightPath = '/v1/assistant/daily-insight';
const String balancePath = '/v1/reports/balance';
const String highlightsPath = '/v1/assistant/highlights';

/// Вызовы для экрана «Обзор». Ошибки — [ApiException] из [ApiClient]; «квота исчерпана» у карточки —
/// `ApiRateLimited` (у отчёта квоты нет).
class OverviewApi {
  OverviewApi(this._client);

  final ApiClient _client;

  Future<InsightCard> dailyInsight() async =>
      InsightCard.fromJson(await _client.getJson(dailyInsightPath));

  Future<BalanceSummary> balance() async =>
      BalanceSummary.fromJson(await _client.getJson(balancePath));

  /// Плитки карточки наверху «Обзора» (`GET /v1/assistant/highlights`, модели нет, квоты нет).
  Future<Highlights> highlights() async =>
      Highlights.fromJson(await _client.getJson(highlightsPath));
}
