import '../../../core/network/api_client.dart';
import '../../../core/network/api_error.dart';
import 'control_models.dart';

const String controlFindingsPath = '/v1/control/findings';
const String controlFindingPath = '/v1/control/finding';
const String controlStatusPath = '/v1/control/status';
const String controlQualityPath = '/v1/control/quality';
const String controlSummaryPath = '/v1/control/summary';

/// Вызовы экранов «Контроль учёта». Ошибки — [ApiException] из [ApiClient]; `401`, `403` и `503` подписки ведёт сам клиент. Ключи и тексты
/// находок нигде не сохраняются и не пишутся в журнал.
class ControlApi {
  ControlApi(this._client);

  final ApiClient _client;

  Future<ControlList> findings({bool includeResolved = false}) async =>
      ControlList.fromJson(
        await _client.getJson(
          controlFindingsPath,
          query: includeResolved ? {'include': 'resolved'} : null,
        ),
      );

  Future<ControlFinding> finding(String key) async => ControlFinding.fromJson(
    await _client.getJson(controlFindingPath, query: {'key': key}),
  );

  /// Ставит статус находке: проверено, скрыто или снова открыта.
  Future<void> setStatus(String key, FindingStatus status) async {
    await _client.postJson(
      controlStatusPath,
      body: {'key': key, 'status': status.key},
    );
  }

  Future<ControlQuality> quality() async =>
      ControlQuality.fromJson(await _client.getJson(controlQualityPath));

  /// Число открытых важных находок для карточки «Обзора».
  Future<int> importantCount() async {
    final json = await _client.getJson(controlSummaryPath);
    final n = json['important_count'];
    if (n is int && n >= 0) return n;
    throw const ApiBadResponse();
  }
}
