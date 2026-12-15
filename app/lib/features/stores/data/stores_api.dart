import '../../../core/network/api_client.dart';
import 'stores_models.dart';

const dimensionsApiPath = '/v1/dimensions';
const storesOverviewApiPath = '/v1/stores/overview';
const storesStoreApiPath = '/v1/stores/store';
const storesEmployeesApiPath = '/v1/stores/employees';

class StoresApi {
  StoresApi(this._client);

  final ApiClient _client;

  Future<Dimensions> dimensions() async =>
      Dimensions.fromJson(await _client.getJson(dimensionsApiPath));

  Future<StoresOverview> overview(String range, {String? storeIds}) async =>
      StoresOverview.fromJson(
        await _client.getJson(
          storesOverviewApiPath,
          query: {'range': range, 'store_ids': ?storeIds},
        ),
      );

  Future<StoreCard> store(String id, String range) async => StoreCard.fromJson(
    await _client.getJson(
      storesStoreApiPath,
      query: {'id': id, 'range': range},
    ),
  );

  Future<EmployeesReport> employees({
    String query = '',
    String? departmentId,
    String sort = 'name',
  }) async => EmployeesReport.fromJson(
    await _client.getJson(
      storesEmployeesApiPath,
      query: {
        if (query.isNotEmpty) 'q': query,
        'department_id': ?departmentId,
        'sort': sort,
      },
    ),
  );
}
