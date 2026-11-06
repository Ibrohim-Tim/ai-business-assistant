import 'package:flutter/material.dart';

import '../../../core/format/money.dart';
import 'overview_messages.dart';

/// Сумма целиком, без многоточия: если не помещается по ширине (крупный шрифт, узкий экран), она
/// уменьшается, но не обрезается и не вылезает за край. Неразрывные пробелы внутри суммы не дают ей
/// перенестись по частям.
class FittedAmount extends StatelessWidget {
  const FittedAmount(this.text, {super.key, required this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(text, style: style),
    );
  }
}

/// Остаток и изменение за 30 дней. Изменение показывается со знаком и стрелкой; при `null` не показывается.
class BalanceView extends StatelessWidget {
  const BalanceView({
    super.key,
    required this.balanceKopecks,
    required this.change30dKopecks,
  });

  final int balanceKopecks;
  final int? change30dKopecks;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final change = change30dKopecks;
    return Container(
      key: const Key('balance-card'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(balanceTitle, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          FittedAmount(
            formatKopecks(balanceKopecks),
            style: theme.textTheme.displaySmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (change != null) ...[
            const SizedBox(height: 8),
            _Change(kopecks: change),
          ],
        ],
      ),
    );
  }
}

class _Change extends StatelessWidget {
  const _Change({required this.kopecks});

  final int kopecks;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (IconData icon, String text, String word) = kopecks > 0
        ? (Icons.arrow_upward, '+${formatKopecks(kopecks)}', 'рост')
        : kopecks < 0
        ? (Icons.arrow_downward, formatKopecks(kopecks), 'снижение')
        : (Icons.remove, formatKopecks(kopecks), 'без изменений');
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 6,
      runSpacing: 2,
      children: [
        Icon(icon, size: 20, semanticLabel: word),
        FittedAmount(
          text,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        Text('за 30 дней', style: theme.textTheme.bodyMedium),
      ],
    );
  }
}
