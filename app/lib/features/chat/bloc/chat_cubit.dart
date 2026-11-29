import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/network/api_error.dart';
import '../data/chat_api.dart';
import '../data/chat_models.dart';
import 'chat_state.dart';

/// Чат «ИИ»: реплики и черновик в памяти, один запрос за раз.
///
/// - Живёт ровно столько, сколько ветка вкладки «ИИ» в оболочке (как Cubit «Обзора»): блокировка, выход, `401`, «Забыли код?» и
///   десятый неверный код уводят из оболочки, Cubit закрывается, а после входа чат пуст. Ничего не пишется на диск, текст вопросов
///   не попадает в журнал (здесь нет ни `print`, ни `debugPrint`).
/// - Не больше [chatMaxMessages] реплик: старые уходят, история всегда начинается с вопроса.
/// - [sendQuestion] и [sendChip] во время запроса игнорируются (возвращают `false`), как и пустой вопрос и вопрос длиннее
///   [chatQuestionMaxLength].
/// - Ошибка — реплика [ChatError] под вопросом. Нет связи, таймаут и `5xx` можно повторить для этого же вопроса ([retry]),
///   `429` (с `Retry-After`) и `400` нет. `401`, `403 subscription_inactive` и `503 subscription_unavailable` (всё [ApiAccessClosed])
///   ничего не рисуют: сессию или подписку уже перевёл `AuthCubit`, экран уходит, вопрос остаётся без ответа.
/// - После [close] запросы не начинаются и состояния не выпускаются.
class ChatCubit extends Cubit<ChatState> {
  ChatCubit({required this._api}) : super(const ChatState());

  final ChatApi _api;
  int _nextId = 1;

  /// Черновик поля ввода живёт здесь, чтобы переживать смену вкладки.
  void setDraft(String text) {
    if (isClosed) return; // тот же текст: Bloc равное состояние не выпускает
    emit(state.copyWith(draft: text));
  }

  /// Отправляет набранный вопрос. `true` — запрос начат; черновик при этом очищается.
  bool sendQuestion(String text) {
    final question = text.trim();
    if (isClosed || state.sending || question.isEmpty) return false;
    if (question.runes.length > chatQuestionMaxLength) return false;
    final id = _addQuestion(
      ChatQuestion(id: _nextId++, text: question),
      clearDraft: true,
    );
    unawaited(_ask(id));
    return true;
  }

  /// Отправляет чип (стартовый или продолжение из ответа сервера); в ленте вопросом становится его подпись.
  bool sendChip(ChatChip chip) {
    if (isClosed || state.sending) return false;
    final id = _addQuestion(
      ChatQuestion(id: _nextId++, text: chip.label, chip: chip),
    );
    unawaited(_ask(id));
    return true;
  }

  /// Повторяет вопрос, на который пришла ошибка, пригодная для повтора. Только для последней реплики ленты: старую ошибку,
  /// после которой разговор пошёл дальше, не повторяют. `true` — запрос начат.
  bool retry(int errorId) {
    if (isClosed || state.sending || state.messages.isEmpty) return false;
    final last = state.messages.last;
    if (last is! ChatError || last.id != errorId || !last.failure.canRetry) {
      return false;
    }
    final question = _questionOf(last.questionId);
    if (question == null) return false;
    emit(
      state.copyWith(
        messages: [...state.messages]..removeLast(),
        sending: true,
      ),
    );
    unawaited(_ask(question.id));
    return true;
  }

  /// Добавляет вопрос в ленту и включает признак запроса; возвращает номер вопроса.
  int _addQuestion(ChatQuestion q, {bool clearDraft = false}) {
    emit(
      state.copyWith(
        messages: _trimmed([...state.messages, q]),
        sending: true,
        draft: clearDraft ? '' : null,
      ),
    );
    return q.id;
  }

  ChatQuestion? _questionOf(int id) {
    for (final m in state.messages) {
      if (m is ChatQuestion && m.id == id) return m;
    }
    return null;
  }

  Future<void> _ask(int questionId) async {
    final question = _questionOf(questionId);
    if (question == null) {
      _finish();
      return;
    }
    try {
      final chip = question.chip;
      final answer = chip != null
          ? await _api.askChip(chip)
          : await _api.askQuestion(question.text);
      _append(ChatReply(id: _nextId++, questionId: questionId, answer: answer));
    } on ApiAccessClosed {
      _finish();
    } on Object catch (e) {
      _append(
        ChatError(
          id: _nextId++,
          questionId: questionId,
          failure: classifyChatFailure(e),
          retryAfterSeconds: e is ApiRateLimited ? e.retryAfterSeconds : null,
        ),
      );
    }
  }

  void _append(ChatMessage message) {
    if (isClosed) return;
    emit(
      state.copyWith(
        messages: _trimmed([...state.messages, message]),
        sending: false,
      ),
    );
  }

  void _finish() {
    if (isClosed || !state.sending) return;
    emit(state.copyWith(sending: false));
  }

  /// Оставляет последние [chatMaxMessages] реплик; лента всегда начинается с вопроса (ответ или ошибка без своего вопроса не
  /// показываются).
  List<ChatMessage> _trimmed(List<ChatMessage> all) {
    var from = all.length > chatMaxMessages ? all.length - chatMaxMessages : 0;
    while (from < all.length && all[from] is! ChatQuestion) {
      from++;
    }
    return from == 0 ? all : all.sublist(from);
  }
}

/// Тип ошибки чата без текстов ответа. `ApiAccessClosed` сюда не попадает: Cubit ловит его раньше.
ChatFailure classifyChatFailure(Object error) => switch (error) {
  ApiNetworkError() => ChatFailure.network,
  ApiTimeout() => ChatFailure.timeout,
  ApiRateLimited() => ChatFailure.rateLimited,
  ApiRejected() => ChatFailure.rejected,
  _ => ChatFailure.server,
};
