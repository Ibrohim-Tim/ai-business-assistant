import 'package:flutter/material.dart' hide Text;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../app/masked_text.dart';
import '../../../app/more_row.dart';
import '../../../core/format/plural.dart';
import '../../../app/theme.dart';
import '../../control/ui/control_widgets.dart' show ImportanceTag;
import '../../control/ui/control_messages.dart' show importanceLabel;
import '../../money/bloc/money_cubit.dart' show MoneySelection;
import '../bloc/messages_cubit.dart';
import '../data/messages_models.dart';

/// Сколько сообщений экран показывает до «Ещё N» (то же число, что `DefaultLimit` реестра на сервере).
const int messagesVisibleLimit = 3;

/// Сообщения экрана одним видом на все экраны (по макету «Контроля учёта»): плашка с меткой важности и готовым текстом, не больше
/// трёх, остальное по «Ещё N». Пустой результат и сбой рисуют пустое место: ни заглушки, ни «всё хорошо».
class ScreenMessagesCard extends StatelessWidget {
  const ScreenMessagesCard({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<MessagesCubit, MoneySelection<MessagesKey, ScreenMessages>>(
        builder: (context, state) {
          final data = state.section.data;
          if (data == null || data.items.isEmpty) {
            return const SizedBox.shrink();
          }
          final theme = Theme.of(context);
          return Container(
            key: const Key('screen-messages'),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: cardDecoration(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  container: true,
                  header: true,
                  child: Text(
                    title,
                    mask: false,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                for (final m in data.items) _MessagePlate(message: m),
                // «Ещё N» раскрывает все сообщения, после раскрытия «Свернуть» возвращает первые три
                if (data.more > 0)
                  MoreRow(
                    key: const Key('messages-more'),
                    text: moreMessages(data.more),
                    onTap: () => context.read<MessagesCubit>().showAll(),
                  )
                else if (state.key.all &&
                    data.items.length > messagesVisibleLimit)
                  MoreRow(
                    key: const Key('messages-collapse'),
                    text: '',
                    expanded: true,
                    onTap: () {},
                    onCollapse: () => context.read<MessagesCubit>().collapse(),
                  ),
              ],
            ),
          );
        },
      );
}

class _MessagePlate extends StatelessWidget {
  const _MessagePlate({required this.message});

  final ScreenMessage message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: context.masked(
        '${importanceLabel(message.importance)}. ${message.text}',
      ),
      excludeSemantics: true,
      child: Container(
        key: Key('message-${message.key}'),
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: context.palette.cardBorder),
          borderRadius: BorderRadius.circular(cardRadius),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ImportanceTag(importance: message.importance),
            const SizedBox(height: 6),
            Text(message.text, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}
