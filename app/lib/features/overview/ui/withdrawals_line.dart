import 'package:flutter/material.dart' hide Text;

import '../../../app/masked_text.dart';

import '../../../app/capped_scale.dart';
import '../../../app/open_card.dart';
import '../../../app/theme.dart';
import '../data/highlights_models.dart';

/// Строка «Изъято из кассы» под карточкой компании: готовая строка сервера и пояснение, почему прибыль и остаток различаются.
/// Не плитка и не расход. Показывается, только если сервер прислал `withdrawals` (сумма за три месяца не ноль); нажатие ведёт
/// в «Остаток». Смысл несут слова, цвета у строки нет.
class WithdrawalsLineCard extends StatelessWidget {
  const WithdrawalsLineCard({super.key, required this.line, this.onOpen});

  final WithdrawalsLine line;

  /// Переход в «Остаток»; `null` — строка без нажатия.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return OpenCard(
      key: const Key('withdrawals-line'),
      onOpen: onOpen,
      decoration: cardDecoration(
        context,
        color: theme.colorScheme.surface,
        borderColor: theme.colorScheme.outlineVariant,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CappedScale(
            child: Text(
              line.headline,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (line.explanation.isNotEmpty) ...[
            const SizedBox(height: 4),
            CappedScale(
              child: Text(
                line.explanation,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
