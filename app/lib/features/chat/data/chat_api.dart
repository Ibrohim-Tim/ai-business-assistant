import '../../../core/network/api_client.dart';
import 'chat_models.dart';

const String chatPath = '/v1/assistant/chat';

/// Предел вопроса в знаках: тот же, что у сервера (`invalid_question` длиннее).
const int chatQuestionMaxLength = 300;

/// Вызов чата `POST /v1/assistant/chat`. Тело ровно одно из двух: `question` или `chip`. Ошибки — [ApiException] из [ApiClient]:
/// `429` — `ApiRateLimited` (с `retryAfterSeconds`), `400` — `ApiRejected`, `5xx` — `ApiServerError`; `401`, `403` и `503` подписки
/// ведёт сам клиент. Текст вопроса нигде не сохраняется и не пишется в журнал.
class ChatApi {
  ChatApi(this._client);

  final ApiClient _client;

  /// Вопрос текстом.
  Future<ChatAnswer> askQuestion(String question) async => ChatAnswer.fromJson(
    await _client.postJson(chatPath, body: {'question': question}),
  );

  /// Вопрос-чип (стартовый или продолжение из прошлого ответа).
  Future<ChatAnswer> askChip(ChatChip chip) async => ChatAnswer.fromJson(
    await _client.postJson(chatPath, body: {'chip': chip.toJson()}),
  );
}
