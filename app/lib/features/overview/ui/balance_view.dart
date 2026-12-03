import 'package:flutter/material.dart' hide Text;

import '../../../app/masked_text.dart';

import '../../../app/capped_scale.dart';
import '../../../app/open_card.dart';
import '../../../app/theme.dart';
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
    this.onOpen,
  });

  final int balanceKopecks;
  final int? change30dKopecks;

  /// Переход в подробности («Деньги на счёте»); `null` — карточка без нажатия.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final change = change30dKopecks;
    return OpenCard(
      key: const Key('balance-card'),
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
              balanceTitle,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 2),
          FittedAmount(
            formatKopecks(balanceKopecks),
            style: theme.textTheme.displaySmall,
          ),
          if (change != null) ...[
            const SizedBox(height: 4),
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
    // Рост зелёным, снижение коричнево-оранжевым, без изменений серым; стрелка и знак различают и без цвета.
    final (IconData icon, String text, String word, Color color) = kopecks > 0
        ? (
            Icons.arrow_upward,
            '+${formatKopecks(kopecks)}',
            'рост',
            context.palette.calmText,
          )
        : kopecks < 0
        ? (
            Icons.arrow_downward,
            formatKopecks(kopecks),
            'снижение',
            context.palette.warnText,
          )
        : (
            Icons.remove,
            formatKopecks(kopecks),
            'без изменений',
            theme.colorScheme.onSurfaceVariant,
          );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 2,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Стрелка растёт вместе с текстом до масштаба 2,0; направление названо словом рядом, поэтому у значка своей
            // подписи для читалки нет.
            Icon(icon, size: scaledIconSize(context, 20), color: color),
            const SizedBox(width: 4),
            // Flexible: в Row сумма получает ограниченную ширину и при крупном шрифте уменьшается, а не вылезает за край.
            Flexible(
              child: FittedAmount(
                text,
                style: theme.textTheme.labelMedium?.copyWith(color: color),
              ),
            ),
          ],
        ),
        // Слово направления: цвет и стрелка не единственный признак («−12 300 ₽ снижение»).
        Text(
          word,
          key: const Key('balance-change-word'),
          style: theme.textTheme.labelMedium?.copyWith(color: color),
        ),
        Text('за 30 дней', style: theme.subtitle),
      ],
    );
  }
}
