import 'package:equatable/equatable.dart';

import '../data/chat_models.dart';

/// Сколько реплик чат держит в памяти (вопросы и ответы вместе: десять вопросов с ответами).
const int chatMaxMessages = 20;

/// Почему вопрос не получил ответа. Текстов ответа сервера здесь нет.
enum ChatFailure {
  /// Запрос не дошёл: нет сети, обрыв, ошибка TLS. Повтор имеет смысл.
  network,

  /// Сервер не ответил вовремя. Повтор имеет смысл.
  timeout,

  /// `5xx`, непонятный ответ и прочее на стороне сервера. Повтор имеет смысл.
  server,

  /// `429`: квота чата исчерпана. Повтора нет: он сразу получил бы тот же отказ.
  rateLimited,

  /// `4xx` кроме `401`, `403` и `429` (например, `400`): тот же вопрос снова ничего не изменит. Повтора нет.
  rejected,
}

extension ChatFailureRetry on ChatFailure {
  /// Можно ли повторить именно этот вопрос.
  bool get canRetry =>
      this != ChatFailure.rateLimited && this != ChatFailure.rejected;
}

/// Реплика чата. Нумеруется по порядку появления внутри одного Cubit; текст и ответы живут только в памяти.
sealed class ChatMessage extends Equatable {
  const ChatMessage(this.id);

  final int id;
}

/// Вопрос пользователя: набранный текст ([chip] пуст) или нажатый чип (в [text] его подпись).
class ChatQuestion extends ChatMessage {
  const ChatQuestion({required int id, required this.text, this.chip})
    : super(id);

  final String text;
  final ChatChip? chip;

  @override
  bool? get stringify => false; // в toString ни вопросов, ни ответов

  @override
  List<Object?> get props => [id, text, chip];
}

/// Ответ сервера на вопрос [questionId].
class ChatReply extends ChatMessage {
  const ChatReply({
    required int id,
    required this.questionId,
    required this.answer,
  }) : super(id);

  final int questionId;
  final ChatAnswer answer;

  @override
  bool? get stringify => false; // в toString ни вопросов, ни ответов

  @override
  List<Object?> get props => [id, questionId, answer];
}

/// Вопрос [questionId] остался без ответа. [retryAfterSeconds] — `Retry-After` при [ChatFailure.rateLimited].
class ChatError extends ChatMessage {
  const ChatError({
    required int id,
    required this.questionId,
    required this.failure,
    this.retryAfterSeconds,
  }) : super(id);

  final int questionId;
  final ChatFailure failure;
  final int? retryAfterSeconds;

  @override
  bool? get stringify => false; // в toString ни вопросов, ни ответов

  @override
  List<Object?> get props => [id, questionId, failure, retryAfterSeconds];
}

/// Состояние чата: реплики (не больше [chatMaxMessages]), идёт ли запрос и черновик поля ввода. Пока [sending], новый
/// вопрос не принимается. Equatable без `stringify`: в `toString` текстов вопросов нет.
class ChatState extends Equatable {
  const ChatState({
    this.messages = const [],
    this.sending = false,
    this.draft = '',
  });

  final List<ChatMessage> messages;
  final bool sending;
  final String draft;

  bool get isEmpty => messages.isEmpty;

  ChatState copyWith({
    List<ChatMessage>? messages,
    bool? sending,
    String? draft,
  }) => ChatState(
    messages: messages ?? this.messages,
    sending: sending ?? this.sending,
    draft: draft ?? this.draft,
  );

  @override
  bool? get stringify => false; // в toString ни вопросов, ни ответов

  @override
  List<Object?> get props => [messages, sending, draft];
}
