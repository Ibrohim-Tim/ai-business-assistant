import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;

import 'capped_scale.dart';
import 'masked_text.dart';
import 'theme.dart';

/// Высота закреплённой верхней панели: кнопка «назад» не ниже 48.
const double detailTopBarHeight = 48;

/// Пока прокручено меньше этого, маленького заголовка в панели нет (большой заголовок ещё виден), линии под панелью тоже.
const double detailTitleAppearsAt = 40;

/// Доля ширины панели, которую может занять кнопка «назад» (и её невидимая копия справа): заголовок получает остальное.
const double detailBarSideShare = 0.4;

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
          // «назад» слева, заголовок по центру ЭКРАНА: справа стоит пустое место ширины кнопки (меряется по тексту подписи), поэтому заголовок симметричен
          // и при длинной подписи сжимается с многоточием, а не съезжает вправо
          child: LayoutBuilder(
            builder: (context, box) {
              final side = box.maxWidth * detailBarSideShare;
              final labelWidth = _backLabelWidths(context, backLabel);
              // подпись переносится по словам внутри своей доли; если самое длинное слово в неё не влезает (крупный шрифт на узком экране),
              // слово рвалось бы посреди: тогда кнопка берёт сколько нужно, зеркала справа нет и заголовок занимает остаток
              final symmetric = labelWidth.longestWord <= side;
              return Row(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: symmetric ? side : box.maxWidth,
                    ),
                    child: _BackButton(
                      label: backLabel,
                      semanticLabel: backSemanticLabel,
                      onTap: onBack,
                      buttonKey: backKey,
                    ),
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
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  // пустое место ширины кнопки: заголовок остаётся по центру экрана при любой подписи
                  if (symmetric)
                    SizedBox(width: math.min(labelWidth.whole, side)),
                ],
              );
            },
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
  final Key? buttonKey;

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

/// Ширина кнопки «назад» по подписи: целиком в одну строку ([whole]: значок, подпись, отступ, не меньше 48) и по самому длинному
/// слову ([longestWord], с тем же значком и отступом). Меряется отдельно, с тем же шрифтом и пределом масштаба, что у самой кнопки,
/// чтобы подпись не дублировалась виджетом.
({double whole, double longestWord}) _backLabelWidths(
  BuildContext context,
  String label,
) {
  final style = Theme.of(context).textTheme.titleMedium
      ?.copyWith(fontWeight: FontWeight.w600);
  final scaler = MediaQuery.textScalerOf(context)
      .clamp(maxScaleFactor: headingMaxTextScale);
  double measure(String text) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final width = painter.width + 28 + 8;
    painter.dispose();
    return width < 48 ? 48 : width;
  }

  var longest = 48.0;
  for (final word in label.split(' ')) {
    if (word.isEmpty) continue;
    final w = measure(word);
    if (w > longest) longest = w;
  }
  return (whole: measure(label), longestWord: longest);
}
