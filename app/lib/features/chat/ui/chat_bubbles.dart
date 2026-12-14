import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;

import '../../../app/masked_text.dart';

import '../../../app/button_label.dart';
import '../../../app/capped_scale.dart';
import '../../../app/theme.dart';
import '../../../core/state/failure_texts.dart' show retryLabel;
import '../bloc/chat_state.dart';
import '../data/chat_models.dart';
import 'chat_messages.dart';

// Пузыри чата, вариант V1 владельца (`~/Desktop/app_screens/chat_5b`): весь ответ в одном пузыре. Цвета и шрифты только из темы
// (`context.palette`, `ColorScheme`, `TextTheme`), новых цветов нет.

/// Доля ширины, которую занимает пузырь.
const double chatBubbleWidthFactor = 0.92;

/// Радиус пузыря и «хвостика» у угла, откуда он говорит.
const double _bubbleRadius = 14;
const double _tailRadius = 4;

/// Предел масштаба крупного значения главной цифры: на максимальном шрифте «1 500 000 ₽» иначе не влезает в пузырь.
const double chatValueMaxTextScale = 1.6;

/// Масштаб текста, с которого строка списка раскладывается в столбец (сумма под именем), а не в ряд.
const double chatStackItemsFrom = 1.4;

/// Слово, с которого начинается подробность строки про просрочку («просрочено на 71 день»): такая подробность идёт цветом ошибки.
const String chatOverduePrefix = 'просрочено';

/// Подсказка в подписях для чтения: «Вы спросили: …», «Ответ: …», «Спросить: …».
String questionSemantics(String text) => 'Вы спросили: $text';
String answerSemantics(String body) => 'Ответ: $body';
String chipSemantics(String label) => 'Спросить: $label';

String _sentence(String s) {
  final t = s.trim();
  if (t.isEmpty) return '';
  final last = t[t.length - 1];
  return '.!?:'.contains(last) ? t : '$t.';
}

/// Весь ответ одним текстом для чтения вслух, в порядке пузыря: заголовок, подпись и значение, сообщение, заметки, строки, данные.
String answerReadout(ChatAnswer a) {
  final parts = <String>[
    _sentence(a.title),
    if (a.headline != null)
      _sentence('${a.headline!.label} ${a.headline!.value}'),
    _sentence(a.message),
    for (final n in a.notes) _sentence(n),
    for (final it in a.items)
      _sentence(
        [it.name, it.detail, it.amount].where((e) => e.isNotEmpty).join(', '),
      ),
    _sentence(a.dataLine),
    _sentence(a.disclaimer),
  ];
  return parts.where((e) => e.isNotEmpty).join(' ');
}

/// Коротко для объявления при появлении ответа: сообщение целиком или заголовок с главной цифрой.
String answerAnnouncement(ChatAnswer a) {
  if (a.message.isNotEmpty) return answerSemantics(_sentence(a.message));
  final h = a.headline;
  final body = h == null
      ? _sentence(a.title)
      : _sentence(
          '${a.title.isEmpty ? '' : '${a.title}. '}${h.label} ${h.value}',
        );
  return answerSemantics(body.isEmpty ? _sentence(a.dataLine) : body);
}

BorderRadius _bubbleShape({required bool mine}) => BorderRadius.only(
  topLeft: const Radius.circular(_bubbleRadius),
  topRight: const Radius.circular(_bubbleRadius),
  bottomLeft: Radius.circular(mine ? _bubbleRadius : _tailRadius),
  bottomRight: Radius.circular(mine ? _tailRadius : _bubbleRadius),
);

/// Ограничивает ширину пузыря долей ширины экрана.
class _BubbleBox extends StatelessWidget {
  const _BubbleBox({required this.alignment, required this.child});

  final AlignmentGeometry alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Align(
      alignment: alignment,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: constraints.maxWidth * chatBubbleWidthFactor,
        ),
        child: child,
      ),
    ),
  );
}

/// Пузырь пользователя справа: заливка акцента (как у кнопок, в обеих темах брендовая) и текст на ней.
class ChatQuestionBubble extends StatelessWidget {
  const ChatQuestionBubble({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return _BubbleBox(
      alignment: Alignment.centerRight,
      child: Semantics(
        container: true,
        label: context.masked(questionSemantics(text)),
        excludeSemantics: true,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: p.accentFill,
            borderRadius: _bubbleShape(mine: true),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(color: p.onAccent),
            ),
          ),
        ),
      ),
    );
  }
}

/// Оболочка пузыря ответа слева: карточка темы с рамкой.
class _ReplyShell extends StatelessWidget {
  const _ReplyShell({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return _BubbleBox(
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.card,
          borderRadius: _bubbleShape(mine: false),
          border: Border.all(color: p.cardBorder),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: child,
        ),
      ),
    );
  }
}

/// Простой текст в пузыре ответа: приветствие, «Ищу ответ». [live] не ставится нигде: объявляет ответ экран, один раз.
class ChatTextBubble extends StatelessWidget {
  const ChatTextBubble({
    super.key,
    required this.text,
    this.semanticsLabel,
    this.color,
  });

  final String text;

  /// Подпись для чтения, если она не равна тексту.
  final String? semanticsLabel;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _ReplyShell(
      child: Semantics(
        container: true,
        label: context.masked(semanticsLabel ?? text),
        excludeSemantics: true,
        child: Text(
          text,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: color ?? context.palette.text,
          ),
        ),
      ),
    );
  }
}

/// «Ищу ответ»: пока идёт запрос. Без анимации вовсе, поэтому «без движения» ничего не меняет; в чтении не live-region.
class ChatLoadingBubble extends StatelessWidget {
  const ChatLoadingBubble({super.key});

  @override
  Widget build(BuildContext context) =>
      const ChatTextBubble(key: Key('chat-loading'), text: chatLoadingText);
}

/// Ответ сервера одним пузырём (вариант V1): «Показываю: …», подпись и значение главной цифры, сообщение, заметки, строки, «Данные на …».
class ChatAnswerBubble extends StatelessWidget {
  const ChatAnswerBubble({super.key, required this.answer});

  final ChatAnswer answer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final muted = theme.textTheme.bodySmall?.copyWith(color: p.textSecondary);
    final a = answer;
    return _ReplyShell(
      child: Semantics(
        container: true,
        label: context.masked(answerSemantics(answerReadout(a))),
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (a.title.isNotEmpty) Text(a.title, style: muted),
            if (a.headline != null) ...[
              SizedBox(height: a.title.isEmpty ? 0 : 8),
              Text(a.headline!.label, style: muted),
              CappedScale(
                maxScale: chatValueMaxTextScale,
                child: Text(
                  a.headline!.value,
                  key: const Key('chat-headline-value'),
                  style: theme.textTheme.headlineSmall?.copyWith(color: p.text),
                ),
              ),
            ],
            if (a.message.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(top: a.title.isEmpty ? 0 : 8),
                child: Text(
                  a.message,
                  style: theme.textTheme.bodyMedium?.copyWith(color: p.text),
                ),
              ),
            for (final n in a.notes)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(n, style: muted),
              ),
            if (a.items.isNotEmpty) const SizedBox(height: 6),
            for (final it in a.items) ChatItemRow(item: it),
            if (a.dataLine.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  a.dataLine,
                  key: const Key('chat-data-line'),
                  style: muted,
                ),
              ),
            if (a.disclaimer.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(a.disclaimer, style: muted),
              ),
          ],
        ),
      ),
    );
  }
}

/// Строка списка: имя и подробности слева (подробность про просрочку цветом ошибки), сумма справа. На крупном шрифте сумма уходит
/// под имя: рядом им не хватает ширины; так же ведёт себя подпись словами вместо суммы.
class ChatItemRow extends StatelessWidget {
  const ChatItemRow({super.key, required this.item});

  final ChatItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final overdue = item.detail.startsWith(chatOverduePrefix);
    final name = Text(
      item.name,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: p.text,
        fontWeight: FontWeight.w600,
      ),
    );
    final detail = item.detail.isEmpty
        ? null
        : Text(
            item.detail,
            style: theme.textTheme.bodySmall?.copyWith(
              color: overdue ? p.error : p.textSecondary,
            ),
          );
    final amount = Text(
      item.amount,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: p.text,
        fontWeight: FontWeight.w600,
      ),
    );
    // Слова вместо суммы («сумма пока неизвестна») длинные: рядом с названием они сжали бы его в узкий столбец, поэтому идут под ним.
    final textual = !item.amount.contains(RegExp(r'\d'));
    final stacked =
        textual ||
        MediaQuery.textScalerOf(context).scale(1) >= chatStackItemsFrom;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: p.cardBorder)),
      ),
      child: stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [name, ?detail, amount],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [name, ?detail],
                  ),
                ),
                const SizedBox(width: 8),
                Padding(padding: const EdgeInsets.only(top: 0), child: amount),
              ],
            ),
    );
  }
}

/// Ошибка под вопросом: текст цветом ошибки и, где повтор имеет смысл, «Повторить» для этого вопроса.
class ChatErrorBubble extends StatelessWidget {
  const ChatErrorBubble({
    super.key,
    required this.failure,
    this.retryAfterSeconds,
    this.onRetry,
  });

  final ChatFailure failure;
  final int? retryAfterSeconds;

  /// Нажатие «Повторить»; `null` — кнопки нет (429, 400, не последняя ошибка).
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    final text = chatFailureText(failure, retryAfterSeconds: retryAfterSeconds);
    return _ReplyShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            container: true,
            label: context.masked(answerSemantics(text)),
            excludeSemantics: true,
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(color: p.error),
            ),
          ),
          if (onRetry != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton(
                key: const Key('chat-retry'),
                onPressed: onRetry,
                child: const ButtonLabel(retryLabel),
              ),
            ),
        ],
      ),
    );
  }
}

/// Чипы переносятся по строкам. [highlightFirst] — первый чип с рамкой акцента (подсказка «спросите это дальше»).
class ChatChips extends StatelessWidget {
  const ChatChips({
    super.key,
    required this.chips,
    required this.onTap,
    this.highlightFirst = false,
  });

  final List<ChatChip> chips;
  final void Function(ChatChip chip) onTap;
  final bool highlightFirst;

  @override
  Widget build(BuildContext context) {
    if (chips.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (var i = 0; i < chips.length; i++)
          _ChipButton(
            chip: chips[i],
            accent: highlightFirst && i == 0,
            onTap: () => onTap(chips[i]),
          ),
      ],
    );
  }
}

/// Высота цели касания чипа и кнопки отправки: не меньше 44 pt.
const double chatMinTarget = 44;

/// Высота чипа: 48, а не 44. Слой 5 гоняет и правило Android (не меньше 48 dp), чип с текстом в одну строку при 44 его не проходил.
const double chatChipMinHeight = 48;

class _ChipButton extends StatelessWidget {
  const _ChipButton({
    required this.chip,
    required this.accent,
    required this.onTap,
  });

  final ChatChip chip;
  final bool accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.palette;
    return Semantics(
      container: true,
      button: true,
      label: context.masked(chipSemantics(chip.label)),
      excludeSemantics: true,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: chatChipMinHeight,
          // чип одной строкой не шире экрана: длинная подпись переносится внутри
          maxWidth: math.max(
            chatMinTarget,
            MediaQuery.sizeOf(context).width - 2 * screenPadding,
          ),
        ),
        child: Material(
          color: p.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(controlRadius),
            side: BorderSide(color: accent ? p.accent : p.cardBorder),
          ),
          child: InkWell(
            key: Key('chat-chip-${chip.intent}-${chip.period ?? ''}'),
            customBorder: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(controlRadius),
            ),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Text(
                chip.label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: accent ? p.accent : p.text,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
