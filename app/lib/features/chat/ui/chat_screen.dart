import 'package:flutter/material.dart' hide Text;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';

import '../../../app/capped_scale.dart';
import '../../../app/stale_data_notice.dart' show StaleDataBanner;
import '../../../app/tab_title_bar.dart';
import '../../../app/theme.dart';
import '../bloc/chat_cubit.dart';
import '../bloc/chat_state.dart';
import '../data/chat_api.dart';
import '../data/chat_models.dart';
import '../domain/chat_chips.dart';
import 'chat_bubbles.dart';
import 'chat_messages.dart';

const String chatTitle = 'Спросить у ИИ';
const String chatInputHint = 'Напишите вопрос';
const String chatSendLabel = 'Отправить';

/// Идентификатор узла семантики заголовка группы чипов пустого чата. По нему слой 5 пропускает пиксельную проверку контраста
/// Flutter для этих заголовков и считает их контраст по цветам (`integration_test/support/chat_group_contrast.dart`): окно проверки
/// Flutter — вся строка заголовка (текст занимает около 1% окна), и самым частым «тёмным» цветом на устройстве оказывается сглаженный
/// пиксель (11% цвета текста), а не сам текст.
const String chatGroupSemanticsId = 'chat-group-title';

/// Плашка над ответом, который старше трёх суток: «Данные на 24 сентября 2026 года: они старше трёх дней.»
String chatStaleText(String dataLine) => '$dataLine: они старше трёх дней.';

/// Экран чата «ИИ» (вариант V1): лента пузырей, чипы под последним ответом и поле ввода внизу. Состояние — `ChatCubit` ветки
/// вкладки (реплики и черновик в памяти). Лента — обычный список, прокрученный к последней реплике при новом сообщении и при
/// открытии клавиатуры (порядок чтения вслух сверху вниз, как в ленте); ответ объявляется один раз при появлении.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scroll = ScrollController();
  double _lastInset = 0;
  late ChatState _prev;

  ChatCubit get _cubit => context.read<ChatCubit>();

  @override
  void initState() {
    super.initState();
    _prev = context.read<ChatCubit>().state;
    _controller.text = _prev.draft;
    WidgetsBinding.instance.addObserver(this);
    // вернулись на вкладку с перепиской: сразу к последней реплике; пустой экран остаётся сверху
    if (!context.read<ChatCubit>().state.isEmpty) {
      _scrollToEndAfterFrame(animate: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Открылась клавиатура: поле ввода поднялось, последняя реплика остаётся на виду.
  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final view = View.of(context);
    final inset = view.viewInsets.bottom / view.devicePixelRatio;
    if (inset > _lastInset) _scrollToEndAfterFrame();
    _lastInset = inset;
  }

  void _scrollToEndAfterFrame({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      if (!animate || MediaQuery.disableAnimationsOf(context)) {
        _scroll.jumpTo(end);
      } else {
        _scroll.animateTo(
          end,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _submit() {
    _cubit.sendQuestion(_controller.text);
  }

  void _onState(BuildContext context, ChatState after) {
    final before = _prev;
    _prev = after;
    // черновик, который Cubit сам очистил после отправки, уходит и из поля
    if (after.draft != _controller.text) {
      _controller.value = TextEditingValue(
        text: after.draft,
        selection: TextSelection.collapsed(offset: after.draft.length),
      );
    }
    if (before.messages.length != after.messages.length ||
        before.sending != after.sending) {
      _scrollToEndAfterFrame();
    }
  }

  /// Ответ или ошибка появились в конце ленты: объявляем один раз (повтор «Ищу ответ» и смена черновика не объявляются).
  bool _answerAppeared(ChatState before, ChatState after) {
    if (after.messages.isEmpty) return false;
    final last = after.messages.last;
    if (last is! ChatReply && last is! ChatError) return false;
    return before.messages.isEmpty || before.messages.last.id != last.id;
  }

  void _announce(BuildContext context, ChatState state) {
    final last = state.messages.last;
    final text = switch (last) {
      ChatReply(:final answer) => answerAnnouncement(answer),
      ChatError(:final failure, :final retryAfterSeconds) => answerSemantics(
        chatFailureText(failure, retryAfterSeconds: retryAfterSeconds),
      ),
      _ => '',
    };
    if (text.isEmpty) return;
    SemanticsService.sendAnnouncement(
      View.of(context),
      text,
      Directionality.of(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return MultiBlocListener(
      listeners: [
        BlocListener<ChatCubit, ChatState>(
          listenWhen: (a, b) =>
              a.draft != b.draft ||
              a.messages.length != b.messages.length ||
              a.sending != b.sending,
          listener: _onState,
        ),
        BlocListener<ChatCubit, ChatState>(
          listenWhen: _answerAppeared,
          listener: _announce,
        ),
      ],
      child: Scaffold(
        backgroundColor: p.background,
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: TabTitleOverlay(
                  title: chatTitle,
                  controller: _scroll,
                  child: BlocBuilder<ChatCubit, ChatState>(
                    buildWhen: (a, b) =>
                        a.messages != b.messages || a.sending != b.sending,
                    builder: (context, state) => _Feed(
                      state: state,
                      controller: _scroll,
                      onChip: _cubit.sendChip,
                      onRetry: _cubit.retry,
                    ),
                  ),
                ),
              ),
              _InputBar(
                controller: _controller,
                onChanged: _cubit.setDraft,
                onSubmit: _submit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Лента: заголовок, приветствие и чипы по группам (пока чат пуст) либо реплики, «Ищу ответ» и чипы под последним ответом.
class _Feed extends StatelessWidget {
  const _Feed({
    required this.state,
    required this.controller,
    required this.onChip,
    required this.onRetry,
  });

  final ChatState state;
  final ScrollController controller;
  final void Function(ChatChip chip) onChip;
  final void Function(int errorId) onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final messages = state.messages;
    return ListView(
      key: const Key('chat-screen'),
      controller: controller,
      padding: const EdgeInsets.fromLTRB(screenPadding, 20, screenPadding, 12),
      children: [
        CappedScale(
          child: Semantics(
            container: true,
            header: true,
            child: Text(chatTitle, style: theme.textTheme.headlineLarge),
          ),
        ),
        const SizedBox(height: cardGap),
        if (messages.isEmpty) ...[
          const ChatTextBubble(key: Key('chat-greeting'), text: chatGreeting),
          for (final group in chatChipGroups) ...[
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 6, left: 2),
              child: Semantics(
                header: true,
                identifier: chatGroupSemanticsId,
                child: Text(
                  group.title,
                  // ключ по названию: слои симулятора ищут заголовок группы в ленте, а не по тексту (тот же текст стоит и на панели вкладок)
                  key: ValueKey('chat-group-${group.title}'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: p.textSecondary,
                  ),
                ),
              ),
            ),
            ChatChips(chips: group.chips, onTap: onChip),
          ],
        ] else
          for (var i = 0; i < messages.length; i++)
            Padding(
              key: ValueKey('chat-message-${messages[i].id}'),
              padding: const EdgeInsets.only(bottom: 8),
              child: _MessageView(
                message: messages[i],
                isLast: i == messages.length - 1,
                sending: state.sending,
                onChip: onChip,
                onRetry: onRetry,
              ),
            ),
        if (state.sending) const ChatLoadingBubble(),
      ],
    );
  }
}

class _MessageView extends StatelessWidget {
  const _MessageView({
    required this.message,
    required this.isLast,
    required this.sending,
    required this.onChip,
    required this.onRetry,
  });

  final ChatMessage message;
  final bool isLast;
  final bool sending;
  final void Function(ChatChip chip) onChip;
  final void Function(int errorId) onRetry;

  @override
  Widget build(BuildContext context) => switch (message) {
    ChatQuestion(:final text) => ChatQuestionBubble(text: text),
    ChatReply(:final answer) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (answer.stale && answer.dataLine.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: StaleDataBanner(text: chatStaleText(answer.dataLine)),
          ),
        ChatAnswerBubble(answer: answer),
        // чипы-продолжения только под последним ответом и не во время нового запроса
        if (isLast && !sending && answer.suggestions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ChatChips(
              chips: answer.suggestions,
              onTap: onChip,
              highlightFirst: true,
            ),
          ),
      ],
    ),
    ChatError(:final id, :final failure, :final retryAfterSeconds) =>
      ChatErrorBubble(
        failure: failure,
        retryAfterSeconds: retryAfterSeconds,
        onRetry: isLast && !sending && failure.canRetry
            ? () => onRetry(id)
            : null,
      ),
  };
}

/// Ограничивает набранный текст [limit] знаками (знаками Unicode, как считает сервер, а не единицами UTF-16).
class _RunesLimitFormatter extends TextInputFormatter {
  const _RunesLimitFormatter(this.limit);

  final int limit;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.runes.length <= limit) return newValue;
    // вставка длинного текста: сохраняем первые [limit] знаков, курсор в конец
    final cut = String.fromCharCodes(newValue.text.runes.take(limit));
    return TextEditingValue(
      text: cut,
      selection: TextSelection.collapsed(offset: cut.length),
    );
  }
}

/// Поле ввода внизу: до четырёх строк, счётчик знаков, клавиша «отправить», без автоисправления и подсказок клавиатуры (вопросы
/// о деньгах не должны попадать в обучение клавиатуры), кнопка отправки не меньше 44 pt.
class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.onChanged,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return Container(
      key: const Key('chat-input-bar'),
      padding: const EdgeInsets.fromLTRB(screenPadding, 12, screenPadding, 8),
      decoration: BoxDecoration(
        // Панель того же цвета, что экран, и без линии сверху: лента кончается без границы. Это оформление, а не исправление
        // контраста: падение «Сроки» 1.16 в слое 5 от панели не зависело (цвета в журнале те же до и после неё). Заливка поля своя, ниже.
        color: p.background,
      ),
      child: BlocBuilder<ChatCubit, ChatState>(
        buildWhen: (a, b) => a.draft != b.draft || a.sending != b.sending,
        builder: (context, state) {
          final length = state.draft.runes.length;
          final canSend = !state.sending && state.draft.trim().isNotEmpty;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    // заливка поля карточкой лежит под ним (а не в InputDecoration): подсказка читается на карточке, и проверка контраста
                    // по цвету под текстом видит её (на фоне экрана подсказка 4,38:1)
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: p.card,
                        borderRadius: BorderRadius.circular(controlRadius),
                      ),
                      child: TextField(
                        key: const Key('chat-input'),
                        controller: controller,
                        minLines: 1,
                        maxLines: 4,
                        keyboardType: TextInputType.text,
                        textInputAction: TextInputAction.send,
                        textCapitalization: TextCapitalization.sentences,
                        autocorrect: false,
                        enableSuggestions: false,
                        inputFormatters: const [
                          _RunesLimitFormatter(chatQuestionMaxLength),
                        ],
                        onChanged: onChanged,
                        onSubmitted: (_) => onSubmit(),
                        decoration: const InputDecoration(
                          hintText: chatInputHint,
                          isDense: false,
                          filled: false,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _SendButton(enabled: canSend, onPressed: onSubmit),
                ],
              ),
              if (length > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 4, right: 4),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: ExcludeSemantics(
                      child: Text(
                        '$length/$chatQuestionMaxLength',
                        key: const Key('chat-counter'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: length >= chatQuestionMaxLength
                              ? p.error
                              : p.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.enabled, required this.onPressed});

  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return IconButton.filled(
      key: const Key('chat-send'),
      tooltip: chatSendLabel,
      onPressed: enabled ? onPressed : null,
      icon: const Icon(Icons.send_rounded),
      style: IconButton.styleFrom(
        minimumSize: const Size(chatMinTarget, chatMinTarget),
        fixedSize: const Size(chatMinTarget, chatMinTarget),
        backgroundColor: p.accentFill,
        foregroundColor: p.onAccent,
        disabledBackgroundColor: p.disabledButton,
        disabledForegroundColor: p.textSecondary,
      ),
    );
  }
}
