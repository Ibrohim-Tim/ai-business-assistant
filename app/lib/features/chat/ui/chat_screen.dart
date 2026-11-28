import 'package:flutter/material.dart';

import '../../../app/capped_scale.dart';
import '../../../app/theme.dart';

const String chatTitle = 'ИИ';

/// Заглушка вкладки «ИИ» (этап 1 чата): заголовок и одна строка. Сам чат (пузыри, чипы, поле ввода, история в памяти) придёт
/// следующими этапами на это же место; вкладка, путь `/ai` и панель уже настоящие.
class ChatScreen extends StatelessWidget {
  const ChatScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          key: const Key('chat-screen'),
          padding: const EdgeInsets.fromLTRB(
            screenPadding,
            20,
            screenPadding,
            24,
          ),
          children: [
            CappedScale(
              child: Semantics(
                container: true,
                header: true,
                child: Text(chatTitle, style: theme.textTheme.headlineLarge),
              ),
            ),
            const SizedBox(height: cardGap),
            Text(
              'Раздел готовится.',
              key: const Key('chat-stub'),
              style: theme.textTheme.bodyLarge?.copyWith(
                color: context.palette.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
