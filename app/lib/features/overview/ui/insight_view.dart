import 'package:flutter/material.dart';

import '../data/overview_models.dart';

const String attentionLabel = 'Требует внимания';
const String calmLabel = 'Всё в порядке';
const String infoLabel = 'Справка';
const String partialLabel = 'Проверено не всё';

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
    required this.foreground,
  });

  final List<InsightBadge> badges;
  final Color background;
  final Color foreground;

  static const _alertBackground = Color(0xFFFFF4D6);
  static const _alertForeground = Color(0xFF7A4B00);
  static const _calmBackground = Color(0xFFE6F4EA);
  static const _calmForeground = Color(0xFF0B5D1E);

  factory InsightLook.of(InsightCard card, ColorScheme scheme) {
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
        background: _alertBackground,
        foreground: _alertForeground,
      ),
      InsightVariant.calm => InsightLook(
        badges: badges,
        background: _calmBackground,
        foreground: _calmForeground,
      ),
      InsightVariant.info => InsightLook(
        badges: badges,
        background: scheme.surfaceContainerHighest,
        foreground: scheme.onSurface,
      ),
    };
  }
}

/// Карточка «Обзора»: значки, главное предложение целиком, оговорки под карточкой.
class InsightCardView extends StatelessWidget {
  const InsightCardView({super.key, required this.card});

  final InsightCard card;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = InsightLook.of(card, theme.colorScheme);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          key: const Key('insight-card'),
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: look.background,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: look.foreground.withValues(alpha: 0.4)),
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
              const SizedBox(height: 12),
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
                Expanded(child: Text(note, style: theme.textTheme.bodySmall)),
              ],
            ),
          ),
      ],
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
        Icon(badge.icon, size: 22, color: color),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            badge.label,
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(color: color, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}
