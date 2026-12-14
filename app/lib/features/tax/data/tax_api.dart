import '../../../core/network/api_client.dart';
import 'tax_models.dart';

const taxOverviewApiPath = '/v1/tax/overview';
const taxUsnApiPath = '/v1/tax/usn';
const taxCalendarApiPath = '/v1/tax/calendar';

class TaxApi {
  TaxApi(this._client);

  final ApiClient _client;

  Future<TaxOverview> overview() async =>
      TaxOverview.fromJson(await _client.getJson(taxOverviewApiPath));

  Future<TaxUsn> usn(String period) async => TaxUsn.fromJson(
    await _client.getJson(taxUsnApiPath, query: {'period': period}),
  );

  Future<TaxCalendar> calendar(String filter) async => TaxCalendar.fromJson(
    await _client.getJson(taxCalendarApiPath, query: {'filter': filter}),
  );
}
