import '../../../core/network/api_client.dart';
import '../../stores/data/store_scope.dart';
import 'charts_models.dart';

const String chartsSeriesPath = '/v1/charts/series';

/// Месяцев в рядах по умолчанию (переключатель «3 мес / 6 мес / 12 мес»).
const int defaultChartMonths = 6;

/// Допустимые значения переключателя периода.
const List<int> chartMonthChoices = [3, 6, 12];

/// Вызовы раздела «Графики»: один путь `GET /v1/charts/series`, метрика в параметре `metric`. Ошибки — [ApiException] из
/// [ApiClient]; лимита запросов у графиков нет.
class ChartsApi {
  ChartsApi(this._client, {this.storeScope});

  final ApiClient _client;

  /// Выбранный магазин общего фильтра: к «Доходам и расходам», «Прибыли» и расходам по статьям добавляется `store_ids`; баланс, долги
  /// и платежи не делятся по магазинам, и параметра у них нет.
  final StoreScope? storeScope;

  Future<BalanceChart> balance({int months = defaultChartMonths}) async =>
      BalanceChart.fromJson(
        await _client.getJson(
          chartsSeriesPath,
          query: {'metric': 'balance', 'months': '$months'},
        ),
      );

  Future<CashflowChart> cashflow({int months = defaultChartMonths}) async =>
      CashflowChart.fromJson(
        await _client.getJson(
          chartsSeriesPath,
          query: {
            'metric': 'cashflow',
            'months': '$months',
            'store_ids': ?storeScope?.query,
          },
        ),
      );

  Future<ExpensesChart> expensesByCategory() async => ExpensesChart.fromJson(
    await _client.getJson(
      chartsSeriesPath,
      query: {
        'metric': 'expenses_by_category',
        'store_ids': ?storeScope?.query,
      },
    ),
  );

  /// Расходы по статьям за прошлый месяц целиком (`period=last_month`): переключатель месяца в детали «Расходы по статьям».
  Future<ExpensesChart> expensesLastMonth() async => ExpensesChart.fromJson(
    await _client.getJson(
      chartsSeriesPath,
      query: {
        'metric': 'expenses_by_category',
        'period': 'last_month',
        'store_ids': ?storeScope?.query,
      },
    ),
  );

  Future<AgingChart> receivablesAging() async => AgingChart.fromJson(
    await _client.getJson(
      chartsSeriesPath,
      query: {'metric': 'receivables_aging'},
    ),
  );

  /// Список должников одной корзины «Кто должен» ([bucket] — один из `agingBucketKeys`). Параметр `metric` первым: по нему
  /// считают запросы в журнале сервера.
  Future<DebtorsChart> receivablesDebtors(String bucket) async =>
      DebtorsChart.fromJson(
        await _client.getJson(
          chartsSeriesPath,
          query: {'metric': 'receivables_debtors', 'bucket': bucket},
        ),
      );

  Future<PaymentsChart> payments30d() async => PaymentsChart.fromJson(
    await _client.getJson(chartsSeriesPath, query: {'metric': 'payments_30d'}),
  );
}
