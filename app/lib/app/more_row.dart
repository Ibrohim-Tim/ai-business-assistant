import 'package:flutter/material.dart' hide Text;

import 'masked_text.dart';
import 'money_loader.dart';
import 'theme.dart';

/// Подпись строки после раскрытия.
const String moreRowCollapseLabel = 'Свернуть';

/// Строка «Ещё N <слово> ⌄» вместо кнопки «Показать ещё»: во всю ширину блока, по центру подпись цветом акцента и шеврон вниз, сверху
/// тонкая линия. Нажимается вся строка (высота не меньше 48). После раскрытия строка исчезает (это решает вызывающий: он просто не
/// рисует её) либо, если задан [onCollapse], превращается в «Свернуть ⌃». [loading] вместо подписи показывает индикатор (идёт загрузка
/// следующей порции), [failed] меняет подпись на [failedLabel] (повтор нажатием).
class MoreRow extends StatelessWidget {
  const MoreRow({
    super.key,
    required this.text,
    required this.onTap,
    this.expanded = false,
    this.onCollapse,
    this.loading = false,
    this.failed = false,
    this.failedLabel = 'Не удалось загрузить. Повторить',
  });

  /// «Ещё 24 платежа» (`moreLabel` и слова из `core/format/plural.dart`).
  final String text;
  final VoidCallback onTap;

  /// Список раскрыт: строка показывает «Свернуть ⌃» и вызывает [onCollapse]; без [onCollapse] раскрытая строка пуста.
  final bool expanded;
  final VoidCallback? onCollapse;
  final bool loading;
  final bool failed;
  final String failedLabel;

  @override
  Widget build(BuildContext context) {
    if (expanded && onCollapse == null) return const SizedBox.shrink();
    final p = context.palette;
    final shown = expanded
        ? moreRowCollapseLabel
        : (failed ? failedLabel : text);
    final action = expanded ? onCollapse! : onTap;
    return Semantics(
      container: true,
      button: true,
      label: context.masked(shown),
      excludeSemantics: true,
      onTap: loading ? null : action,
      child: InkWell(
        key: const Key('more-row'),
        onTap: loading ? null : action,
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 48),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: p.cardBorder)),
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: loading
              ? MoneyLoader.inButton()
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        shown,
                        key: const Key('more-row-label'),
                        textAlign: TextAlign.center,
                        mask: false,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: p.accent,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      expanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      key: const Key('more-row-chevron'),
                      size: 22,
                      color: p.accent,
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
