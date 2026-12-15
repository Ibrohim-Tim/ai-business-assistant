import 'package:flutter/material.dart';

import 'theme.dart';

/// Кнопка «вверх» появляется, когда список прокручен больше чем на столько высот окна списка (около двух экранов).
const double scrollToTopAfterScreens = 2;

/// Видимый кружок 28 pt и область нажатия 44 pt (20 pt владельцу показались мелкими).
const double scrollToTopCircle = 28;
const double scrollToTopHitSize = 44;

/// Сколько вверх прокручивается по нажатию.
const Duration scrollToTopDuration = Duration(milliseconds: 300);

/// Круглая кнопка «вверх» справа снизу (один компонент для длинных списков): плавно появляется после прокрутки примерно на два экрана вниз,
/// наверху скрыта; нажатие плавно возвращает список в начало. Кладётся в `Stack` поверх списка, не перекрывает панель вкладок (на
/// внутренних экранах её нет), отступы от краёв считает вызывающий (безопасная область уже учтена `SafeArea` экрана).
class ScrollToTopButton extends StatelessWidget {
  const ScrollToTopButton({super.key, required this.controller});

  final ScrollController controller;

  static bool shouldShow(ScrollController c) {
    if (!c.hasClients) return false;
    final position = c.position;
    return position.hasViewportDimension &&
        c.offset > position.viewportDimension * scrollToTopAfterScreens;
  }

  Future<void> _toTop(BuildContext context) async {
    if (!controller.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      controller.jumpTo(0);
      return;
    }
    await controller.animateTo(
      0,
      duration: scrollToTopDuration,
      curve: Curves.easeInOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Positioned(
      right: screenPadding - 8,
      bottom: 12,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final visible = shouldShow(controller);
          return IgnorePointer(
            ignoring: !visible,
            child: AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              child: Semantics(
                container: true,
                button: true,
                label: 'Наверх',
                excludeSemantics: true,
                onTap: visible ? () => _toTop(context) : null,
                // свой прозрачный Material: волна нажатия рисуется на самой кнопке, над списком, а не на экране позади него
                child: Material(
                  key: const Key('scroll-to-top-material'),
                  type: MaterialType.transparency,
                  child: InkResponse(
                    key: const Key('scroll-to-top'),
                    onTap: () => _toTop(context),
                    radius: scrollToTopHitSize / 2,
                    child: SizedBox(
                      width: scrollToTopHitSize,
                      height: scrollToTopHitSize,
                      child: Center(
                        child: Container(
                          width: scrollToTopCircle,
                          height: scrollToTopCircle,
                          decoration: BoxDecoration(
                            color: p.card,
                            shape: BoxShape.circle,
                            border: Border.all(color: p.cardBorder),
                          ),
                          child: Icon(
                            Icons.arrow_upward_rounded,
                            size: 16,
                            color: p.text,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
