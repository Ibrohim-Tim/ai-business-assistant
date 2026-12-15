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

/// Подпись кнопки «назад» стоит в одну строку и не шире этой доли ширины панели; длиннее она не помещается, и кнопка называется
/// «Назад», как в iOS. Полное название экрана остаётся в подписи для чтения с экрана.
const double detailBackLabelShare = 0.25;

/// Подпись кнопки, когда название предыдущего экрана не влезает в [detailBackLabelShare].
const String detailBackShortLabel = 'Назад';

/// Один размер шрифта у подписи кнопки «назад» и у заголовка панели (по заголовку); различаются начертанием и цветом.
TextStyle detailBarTextStyle(
  BuildContext context, {
  required FontWeight weight,
}) => Theme.of(context).textTheme.titleSmall!.copyWith(fontWeight: weight);

/// Подпись, которую покажет кнопка «назад» на панели шириной [barWidth]: полная в одну строку, если она не шире
/// [detailBackLabelShare] ширины, иначе «Назад». Чистая функция от измеренной ширины, чтобы её проверяли без экрана.
String detailBackLabelFor(
  String label, {
  required double labelWidth,
  required double barWidth,
}) => labelWidth <= barWidth * detailBackLabelShare
    ? label
    : detailBackShortLabel;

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
              final shown = detailBackLabelFor(
                backLabel,
                labelWidth: _textWidth(context, backLabel, FontWeight.w600),
                barWidth: box.maxWidth,
              );
              // кнопка не шире своей доли, справа стоит пустое место такой же ширины: заголовок симметричен и стоит по центру ЭКРАНА
              final buttonWidth = math.min(
                _backButtonWidth(context, shown),
                side,
              );
              return Row(
                children: [
                  SizedBox(
                    width: buttonWidth,
                    child: _BackButton(
                      label: shown,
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
                                    softWrap: false,
                                    overflow: TextOverflow.ellipsis,
                                    style: detailBarTextStyle(
                                      context,
                                      weight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  SizedBox(width: buttonWidth),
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
                    key: const Key('detail-back-label'),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: detailBarTextStyle(
                      context,
                      weight: FontWeight.w600,
                    ).copyWith(color: context.palette.accent),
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

/// Ширина [text] в одну строку тем же шрифтом и с тем же пределом масштаба, что у подписи кнопки: меряется отдельно, чтобы подпись
/// не дублировалась виджетом.
double _textWidth(BuildContext context, String text, FontWeight weight) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: detailBarTextStyle(context, weight: weight),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context)
        .clamp(maxScaleFactor: headingMaxTextScale),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// Ширина кнопки «назад» с подписью [label]: значок, подпись в одну строку, отступ; не меньше 48.
double _backButtonWidth(BuildContext context, String label) {
  final width = _textWidth(context, label, FontWeight.w600) + 28 + 8;
  return width < 48 ? 48 : width;
}
