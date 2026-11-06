import '../../../core/network/api_client.dart';
import 'overview_models.dart';

const String dailyInsightPath = '/v1/assistant/daily-insight';
const String balancePath = '/v1/reports/balance';

/// Вызовы для экрана «Обзор». Ошибки — [ApiException] из [ApiClient]; «квота исчерпана» у карточки —
/// `ApiRateLimited` (у отчёта квоты нет).
class OverviewApi {
  OverviewApi(this._client);

  final ApiClient _client;

  Future<InsightCard> dailyInsight() async =>
      InsightCard.fromJson(await _client.getJson(dailyInsightPath));

  Future<BalanceSummary> balance() async =>
      BalanceSummary.fromJson(await _client.getJson(balancePath));
}
