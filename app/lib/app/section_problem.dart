import 'package:flutter/material.dart';

import '../core/state/failure_texts.dart';
import '../core/state/section.dart';
import 'button_label.dart';

/// Ошибка секции с кнопкой «Повторить» (кроме исчерпанной квоты). [stale]: данные ещё на экране, ошибка про неудачное
/// обновление. Текста ответа сервера в ней нет.
class SectionProblem extends StatelessWidget {
  const SectionProblem({
    super.key,
    required this.failure,
    required this.stale,
    required this.onRetry,
  });

  final SectionFailure failure;
  final bool stale;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(top: stale ? 8 : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.error_outline,
                  size: 18,
                  color: theme.colorScheme.error,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  stale ? staleText(failure) : failureText(failure),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
          if (canRetry(failure))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton(
                onPressed: onRetry,
                child: const ButtonLabel(retryLabel),
              ),
            ),
        ],
      ),
    );
  }
}
