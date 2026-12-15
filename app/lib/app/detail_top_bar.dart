import 'package:flutter/material.dart' hide Text;

import 'capped_scale.dart';
import 'masked_text.dart';
import 'theme.dart';

/// Высота закреплённой верхней панели: кнопка «назад» не ниже 48.
const double detailTopBarHeight = 48;

/// Пока прокручено меньше этого, маленького заголовка в панели нет (большой заголовок ещё виден), линии под панелью тоже.
const double detailTitleAppearsAt = 40;

/// Закреплённая верхняя панель внутренних экранов (одна на все экраны с «назад»): слева «‹ название предыдущего экрана», по центру
/// маленький заголовок (появляется, когда большой заголовок в начале списка ушёл при прокрутке), фон панели цвета экрана, снизу
/// тонкая линия, пока список прокручен. Панель стоит над списком, а не внутри него: при прокрутке она не уходит. Нажатие и подпись
/// для чтения с экрана у кнопки «назад» те же, что были у отдельных кнопок экранов.
class DetailTopBar extends StatelessWidget {
  const DetailTopBar({
    super.key,
    required this.backLabel,
    required this.backSemanticLabel,
    required this.onBack,
    required this.title,
    required this.controller,
    this.backKey = const Key('detail-back'),
  });

  final String backLabel;
  final String backSemanticLabel;
  final VoidCallback onBack;
  final String title;
  final ScrollController controller;
  final Key backKey;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final offset = controller.hasClients ? controller.offset : 0.0;
        final scrolled = offset > 0.5;
        final showTitle = offset > detailTitleAppearsAt;
        return Container(
          key: const Key('detail-top-bar'),
          constraints: const BoxConstraints(minHeight: detailTopBarHeight),
          padding: const EdgeInsets.symmetric(horizontal: screenPadding - 8),
          decoration: BoxDecoration(
            color: Theme.of(context).scaffoldBackgroundColor,
            border: Border(
              bottom: BorderSide(
                color: p.cardBorder.withValues(alpha: scrolled ? 1 : 0),
              ),
            ),
          ),
          child: Row(
            children: [
              _BackButton(
                label: backLabel,
                semanticLabel: backSemanticLabel,
                onTap: onBack,
                buttonKey: backKey,
              ),
              Expanded(
                child: showTitle
                    ? ExcludeSemantics(
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: 1),
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 150),
                          builder: (context, a, child) =>
                              Opacity(opacity: a, child: child),
                          child: Center(
                            child: CappedScale(
                              child: Text(
                                title,
                                key: const Key('detail-bar-title'),
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// «‹ Графики»: область нажатия не меньше 48 в обе стороны, для чтения с экрана подпись вида «Назад к графикам».
class _BackButton extends StatelessWidget {
  const _BackButton({
    required this.label,
    required this.semanticLabel,
    required this.onTap,
    required this.buttonKey,
  });

  final String label;
  final String semanticLabel;
  final VoidCallback onTap;
  final Key buttonKey;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      label: context.masked(semanticLabel),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: buttonKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: detailTopBarHeight,
            minWidth: 48,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.chevron_left_rounded,
                size: 28,
                color: context.palette.accent,
              ),
              Flexible(
                child: CappedScale(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: context.palette.accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }
}
