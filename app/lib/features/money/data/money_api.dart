import '../../../core/network/api_client.dart';
import 'money_models.dart';

const forecastApiPath = '/v1/forecast';
const moneyFlowApiPath = '/v1/money/flow';

class MoneyApi {
  MoneyApi(this._client);

  final ApiClient _client;

  Future<MoneyForecast> forecast(int horizon) async => MoneyForecast.fromJson(
    await _client.getJson(forecastApiPath, query: {'horizon': '$horizon'}),
  );

  Future<MoneyFlow> flow(String period) async => MoneyFlow.fromJson(
    await _client.getJson(moneyFlowApiPath, query: {'period': period}),
  );
}
