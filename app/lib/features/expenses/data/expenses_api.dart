import '../../../core/network/api_client.dart';
import '../../stores/data/store_scope.dart';
import 'expenses_models.dart';

const String expensesOverviewPath = '/v1/reports/expenses/overview';
const String expensesCategoryPath = '/v1/reports/expenses/category';
const String expensesReviewPath = '/v1/reports/expenses/review';
const String expenseDecisionPath = '/v1/expenses/category';

/// Страница «Требует проверки»: столько платежей за запрос.
const int reviewPageSize = 50;

/// Вызовы экранов «Расходы». Ошибки — [ApiException] из [ApiClient]; `401`, `403` и `503` подписки ведёт сам клиент. Названия статей
/// и ключи платежей нигде не сохраняются и не пишутся в журнал.
class ExpensesApi {
  ExpensesApi(this._client, {this.storeScope});

  final ApiClient _client;

  /// Выбранный магазин общего фильтра: у «Расходов» добавляется `store_ids`; пусто или без фильтра запрос прежний.
  final StoreScope? storeScope;

  Future<ExpensesOverview> overview(
    ExpensesRange range, {
    String? period,
  }) async => ExpensesOverview.fromJson(
    await _client.getJson(
      expensesOverviewPath,
      query: {
        'range': range.key,
        'period': ?period,
        'store_ids': ?storeScope?.query,
      },
    ),
  );

  Future<ExpenseCategoryDetail> category(
    String name, {
    required ExpensesRange range,
    String? period,
    required ExpensesBreakdown by,
  }) async => ExpenseCategoryDetail.fromJson(
    await _client.getJson(
      expensesCategoryPath,
      query: {
        'name': name,
        'range': range.key,
        'period': ?period,
        'by': by.key,
        'store_ids': ?storeScope?.query,
      },
    ),
  );

  Future<ExpenseReview> review({int offset = 0}) async =>
      ExpenseReview.fromJson(
        await _client.getJson(
          expensesReviewPath,
          query: {'offset': '$offset', 'limit': '$reviewPageSize'},
        ),
      );

  /// Назначает категорию платежу; [remember] запоминает её для поставщика платежа. Ответ сервера (`remembered`) приложению не нужен.
  Future<void> assign(
    String key,
    String category, {
    required bool remember,
  }) async {
    await _client.postJson(
      expenseDecisionPath,
      body: {'key': key, 'category': category, 'remember': remember},
    );
  }
}
