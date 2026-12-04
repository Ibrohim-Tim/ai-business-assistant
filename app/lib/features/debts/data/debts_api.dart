import '../../../core/network/api_client.dart';
import 'debts_models.dart';

const String debtsPath = '/v1/debts';
const String debtsCounterpartyPath = '/v1/debts/counterparty';
const String debtsTermPath = '/v1/debts/term';

/// Параметры списка «Долги».
class DebtQuery {
  const DebtQuery({
    required this.side,
    this.sort = DebtSort.amount,
    this.filter = DebtFilter.all,
    this.hideSmall = false,
    this.hideAdvances = false,
    this.text = '',
    this.bucket,
  });

  final DebtSide side;
  final DebtSort sort;
  final DebtFilter filter;
  final bool hideSmall;
  final bool hideAdvances;
  final String text;
  final String? bucket;

  DebtQuery copyWith({
    DebtSide? side,
    DebtSort? sort,
    DebtFilter? filter,
    bool? hideSmall,
    bool? hideAdvances,
    String? text,
  }) => DebtQuery(
    side: side ?? this.side,
    sort: sort ?? this.sort,
    filter: filter ?? this.filter,
    hideSmall: hideSmall ?? this.hideSmall,
    hideAdvances: hideAdvances ?? this.hideAdvances,
    text: text ?? this.text,
    bucket: bucket,
  );
}

/// Запросы экрана «Долги». Ошибки — `ApiException` из `ApiClient`.
class DebtsApi {
  DebtsApi(this._client);

  final ApiClient _client;

  Future<DebtsOverview> overview(
    DebtQuery q, {
    int limit = 10,
    int offset = 0,
  }) async => DebtsOverview.fromJson(
    await _client.getJson(
      debtsPath,
      query: {
        'side': q.side.code,
        'sort': q.sort.code,
        'filter': q.filter.code,
        'hide_small': q.hideSmall ? '1' : '0',
        'hide_advances': q.hideAdvances ? '1' : '0',
        if (q.text.trim().isNotEmpty) 'q': q.text.trim(),
        if (q.bucket != null) 'bucket': q.bucket!,
        'limit': '$limit',
        'offset': '$offset',
      },
    ),
  );

  Future<DebtCard> card(DebtSide side, String name) async => DebtCard.fromJson(
    await _client.getJson(
      debtsCounterpartyPath,
      query: {'side': side.code, 'name': name},
    ),
  );

  /// Срок оплаты контрагента; ответ — карточка с новым сроком.
  Future<DebtCard> setTerm(DebtSide side, String name, int days) async =>
      DebtCard.fromJson(
        await _client.putJson(
          debtsTermPath,
          body: {'side': side.code, 'counterparty': name, 'days': days},
        ),
      );

  /// Возврат контрагента к сроку клиента.
  Future<DebtCard> clearTerm(DebtSide side, String name) async {
    return DebtCard.fromJson(
      await _client.deleteJson(
        debtsTermPath,
        query: {'side': side.code, 'name': name},
      ),
    );
  }
}
