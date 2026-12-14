import '../../../core/network/api_client.dart';
import 'messages_models.dart';

const messagesApiPath = '/v1/messages';

class MessagesApi {
  MessagesApi(this._client);

  final ApiClient _client;

  /// Сообщения экрана; `all` отдаёт все, а не первые три («Ещё N»).
  Future<ScreenMessages> screen(
    String screen, {
    String? period,
    bool all = false,
  }) async => ScreenMessages.fromJson(
    await _client.getJson(
      messagesApiPath,
      query: {'screen': screen, 'period': ?period, if (all) 'all': '1'},
    ),
  );
}
