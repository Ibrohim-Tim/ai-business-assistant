import 'package:flutter/material.dart' hide Text;

import '../capped_scale.dart';
import '../masked_text.dart';
import '../theme.dart';

/// Крупный шрифт: сумма и подпись не помещаются рядом, раскладка меняется на вертикальную.
bool isLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(16) / 16 >= 1.6;

/// Переключатель из нескольких вариантов (диапазон, разбивка): ячейки не ниже 48 pt, выбранная названа для чтения с экрана.
class OptionSwitch<T> extends StatelessWidget {
  const OptionSwitch({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    required this.label,
    required this.keyOf,
    this.fitLabels = false,
  });

  /// Подписи не переносятся и не рвутся посреди слова, а уменьшаются по ширине ячейки («Оптимистичный» в трети строки).
  final bool fitLabels;

  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final String label;
  final String Function(T) keyOf;

  Widget _cellText(Widget text) =>
      fitLabels ? FittedBox(fit: BoxFit.scaleDown, child: text) : text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: context.masked(label),
      child: Container(
        decoration: BoxDecoration(
          color: p.card,
          border: Border.all(color: p.cardBorder),
          borderRadius: BorderRadius.circular(cardRadius),
        ),
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            for (final (value, text) in options)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: value == selected,
                  label: context.masked(text),
                  excludeSemantics: true,
                  onTap: () => onSelect(value),
                  child: InkWell(
                    key: Key('option-${keyOf(value)}'),
                    borderRadius: BorderRadius.circular(cardRadius - 4),
                    onTap: () => onSelect(value),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: value == selected ? p.accentFill : null,
                        borderRadius: BorderRadius.circular(cardRadius - 4),
                      ),
                      child: CappedScale(
                        child: _cellText(
                          Text(
                            text,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: value == selected ? p.onAccent : p.text,
                              fontWeight: value == selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
