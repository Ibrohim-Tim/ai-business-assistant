import 'package:flutter/material.dart' hide Text;

import 'capped_scale.dart';
import 'masked_text.dart';
import 'theme.dart';

/// Высота компактной панели с названием вкладки.
const double tabTitleBarHeight = 44;

/// Прокрутка, с которой название начинает проступать, и прокрутка, на которой оно проступило целиком. Крупный заголовок вкладки стоит
/// на 20 pt от верха и занимает около 34 pt, поэтому к 52 pt он уже за верхним краем: панель появляется, когда он уходит, а не раньше.
const double tabTitleFadeStart = 28;
const double tabTitleFadeEnd = 52;

/// Непрозрачность панели при прокрутке [offset]: 0 до [tabTitleFadeStart] (в том числе при оттягивании вниз на iOS), 1 с
/// [tabTitleFadeEnd], между ними линейно. Зависит только от положения прокрутки, времени в ней нет.
double tabTitleOpacityAt(double offset) =>
    ((offset - tabTitleFadeStart) / (tabTitleFadeEnd - tabTitleFadeStart))
        .clamp(0.0, 1.0);

/// Компактная панель с названием главной вкладки (Обзор, Графики, ИИ, Сроки, Ещё), одна на все пять: по центру название уменьшенным
/// шрифтом, снизу тонкая линия. Наверху списка панели нет (рисуется пусто), по мере ухода крупного заголовка она проступает, как в iOS.
/// Состояние берётся из положения [controller], таймеров нет.
class TabTitleBar extends StatelessWidget {
  const TabTitleBar({super.key, required this.title, required this.controller});

  final String title;
  final ScrollController controller;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final offset = controller.hasClients ? controller.offset : 0.0;
        final opacity = tabTitleOpacityAt(offset);
        // нулевая непрозрачность: панели нет вовсе, нажатия проходят к списку
        if (opacity <= 0) return const SizedBox.shrink();
        // название уже читается как заголовок экрана в списке, второй раз диктору оно не нужно
        return ExcludeSemantics(
          child: IgnorePointer(
            child: Opacity(
              opacity: opacity,
              child: Container(
                key: const Key('tab-title-bar'),
                height: tabTitleBarHeight,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: screenPadding),
                decoration: BoxDecoration(
                  color: p.background,
                  border: Border(bottom: BorderSide(color: p.cardBorder)),
                ),
                child: CappedScale(
                  child: Text(
                    title,
                    key: const Key('tab-title-bar-text'),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Список вкладки с панелью названия поверх: панель лежит у верхнего края под безопасной областью и закрывает только то, что уже
/// прокручено за этот край; в начале списка её нет, и разметка вкладки не сдвигается. Одно оформление на все пять вкладок.
class TabTitleOverlay extends StatelessWidget {
  const TabTitleOverlay({
    super.key,
    required this.title,
    required this.controller,
    required this.child,
  });

  final String title;
  final ScrollController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      child,
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: TabTitleBar(title: title, controller: controller),
      ),
    ],
  );
}
