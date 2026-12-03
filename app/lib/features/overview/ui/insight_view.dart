import 'package:flutter/material.dart' hide Text;

import '../../../app/masked_text.dart';

import '../../../app/capped_scale.dart';
import '../../../app/open_card.dart';
import '../../../app/theme.dart';
import '../data/overview_models.dart';

const String attentionLabel = 'Требует внимания';
const String calmLabel = 'Всё в порядке';
const String infoLabel = 'Справка';
const String partialLabel = 'Проверено не всё';

/// Заголовок блока остальных флагов. Без тона на строку «Требует внимания» было бы неверно: среди них бывает
/// прогноз, поэтому формулировка верна для любого вида флага. Числа в заголовке нет.
const String othersHeading = 'Также отмечено';

/// Часть `others` приложение не смогло прочитать: об этом говорится, а не молчится.
const String othersUnreadableText =
    'Часть замечаний не удалось показать. Обновите приложение.';

/// Один значок карточки: значок и подпись вместе, цвет только усиливает.
class InsightBadge {
  const InsightBadge(this.icon, this.label);

  final IconData icon;
  final String label;
}

/// Как выглядит карточка: подписи и цвета. Не зависит от цвета как единственного признака.
class InsightLook {
  const InsightLook({
    required this.badges,
    required this.background,
    required this.border,
    required this.foreground,
  });

  final List<InsightBadge> badges;
  final Color background;
  final Color border;
  final Color foreground;

  /// Цвет значка в блоке остальных флагов: только им и отмечена строка.
  static Color alertForeground(ColorScheme scheme) =>
      AppPalette.of(scheme.brightness).alertText;

  factory InsightLook.of(InsightCard card, ColorScheme scheme) {
    final palette = AppPalette.of(scheme.brightness);
    final variantBadge = switch (card.variant) {
      InsightVariant.alert => const InsightBadge(
        Icons.warning_amber_rounded,
        attentionLabel,
      ),
      InsightVariant.calm => const InsightBadge(
        Icons.check_circle_outline,
        calmLabel,
      ),
      InsightVariant.info => const InsightBadge(Icons.info_outline, infoLabel),
    };
    final partial = card.status == InsightStatus.inconclusive;
    // «Проверено не всё» заменяет нейтральную «Справку», но не заслоняет тревогу и не добавляется к «спокойно»
    // (спокойной неполная проверка не бывает).
    final badges = [
      if (!(partial && card.variant == InsightVariant.info)) variantBadge,
      if (partial) const InsightBadge(Icons.help_outline, partialLabel),
    ];
    return switch (card.variant) {
      InsightVariant.alert => InsightLook(
        badges: badges,
        background: palette.alertBackground,
        border: palette.alertBorder,
        foreground: palette.alertText,
      ),
      InsightVariant.calm => InsightLook(
        badges: badges,
        background: palette.calmBackground,
        border: palette.calmBorder,
        foreground: palette.calmText,
      ),
      // Нейтральная справка: белая карточка с обычной рамкой, ярлык серо-синим (макет «Данных ещё нет»).
      InsightVariant.info => InsightLook(
        badges: badges,
        background: scheme.surface,
        border: scheme.outlineVariant,
        foreground: palette.noteText,
      ),
    };
  }
}

/// Карточка «Обзора»: значки, главное предложение целиком, оговорки под карточкой. С [onOpen] сама карточка (значки и главное
/// предложение) целиком нажимается и ведёт в подробности; оговорки и блок «Также отмечено» без нажатия.
class InsightCardView extends StatelessWidget {
  const InsightCardView({super.key, required this.card, this.onOpen});

  final InsightCard card;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = InsightLook.of(card, theme.colorScheme);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OpenCard(
          key: const Key('insight-card'),
          onOpen: onOpen,
          decoration: cardDecoration(
            context,
            color: look.background,
            borderColor: look.border,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  for (final badge in look.badges)
                    _Badge(badge: badge, color: look.foreground),
                ],
              ),
              const SizedBox(height: 8),
              Text(card.main, style: theme.textTheme.bodyLarge),
            ],
          ),
        ),
        for (final note in card.notes)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    Icons.info_outline,
                    size: 16,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    note,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (card.others.isNotEmpty || card.othersUnreadable)
          _Others(texts: card.others, unreadable: card.othersUnreadable),
      ],
    );
  }
}

/// Остальные флаги под оговорками главной находки: порядок сервера, ничего не сворачивается и не обрезается.
///
/// Оговорки (`notes`) относятся к главной находке и правилам вообще; блок отделён отступом и собственным
/// заголовком, а строки лежат в одной карточке и разделены линиями (макет), поэтому оговорка не читается как
/// относящаяся к чужой строке. Рамка нейтральная, цветом отмечен только значок; значок и текст вместе, цвет не
/// единственный признак.
class _Others extends StatelessWidget {
  const _Others({required this.texts, required this.unreadable});

  final List<String> texts;
  final bool unreadable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: cardGap),
      child: Container(
        key: const Key('others-card'),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        decoration: cardDecoration(
          context,
          color: theme.colorScheme.surface,
          borderColor: theme.colorScheme.outlineVariant,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (texts.isNotEmpty)
              Semantics(
                key: const Key('others-heading'),
                container: true,
                header: true,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: CappedScale(
                    child: Text(
                      othersHeading,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ),
              ),
            for (var i = 0; i < texts.length; i++)
              _OtherTile(
                key: Key('other-$i'),
                icon: Icons.warning_amber_rounded,
                text: texts[i],
              ),
            if (unreadable)
              const _OtherTile(
                key: Key('others-unreadable'),
                icon: Icons.error_outline,
                text: othersUnreadableText,
              ),
          ],
        ),
      ),
    );
  }
}

class _OtherTile extends StatelessWidget {
  const _OtherTile({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              icon,
              size: 20,
              color: InsightLook.alertForeground(theme.colorScheme),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontSize: 14,
                height: 20 / 14,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.badge, required this.color});

  final InsightBadge badge;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Значок растёт вместе с текстом ярлыка, но не дальше масштаба 2,0.
        Icon(badge.icon, size: scaledIconSize(context, 20), color: color),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            badge.label,
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(color: color, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
