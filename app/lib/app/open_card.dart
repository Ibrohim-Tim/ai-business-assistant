import 'package:flutter/material.dart';

import '../features/charts/ui/charts_messages.dart' show openDetailHint;
import 'theme.dart';

/// Карточка «Обзора», целиком ведущая в подробности: справа шеврон «›», вся площадь карточки нажимается (не меньше 48 по высоте),
/// для чтения с экрана это кнопка с подсказкой «Открыть подробности», а текст карточки читается одним целым (подписи внутри
/// склеиваются в подпись кнопки). Без [onOpen] карточка обычная: ни шеврона, ни нажатия, ни кнопки в семантике.
class OpenCard extends StatelessWidget {
  const OpenCard({
    super.key,
    required this.decoration,
    required this.child,
    this.onOpen,
    this.padding = const EdgeInsets.all(16),
  });

  final BoxDecoration decoration;
  final Widget child;

  /// Переход в подробности; `null` — карточка без перехода.
  final VoidCallback? onOpen;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final open = onOpen;
    if (open == null) {
      return Container(
        width: double.infinity,
        padding: padding,
        decoration: decoration,
        child: child,
      );
    }
    return Container(
      width: double.infinity,
      decoration: decoration,
      // MergeSemantics: подписи значков и текста склеиваются в подпись одной кнопки (без неё у кнопки подписи нет, а текст лежит
      // отдельными узлами рядом).
      child: MergeSemantics(
        child: Semantics(
          button: true,
          hint: openDetailHint,
          onTap: open,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: open,
              borderRadius: BorderRadius.circular(cardRadius),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: padding,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: child),
                      const SizedBox(width: 8),
                      ExcludeSemantics(
                        child: Icon(
                          Icons.chevron_right_rounded,
                          size: 24,
                          color: context.palette.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
