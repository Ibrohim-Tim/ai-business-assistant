import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'brand/brand_motion.dart';
import 'money_loader.dart' show moneyLoaderAnimationsEnabled;

// Переходы между заставкой, входом и «Обзором»: кросс-фейд без сдвига. Длительности в одном месте. При «Уменьшить движение»
// (системная настройка) и при выключенном флаге анимаций тестов смена мгновенная.

/// Заставка → вход: фон перетекает из сплошного бирюзового в градиент, надпись летит (`BrandWordmarkHero`, 500 мс).
const Duration splashToLoginTransition = Duration(milliseconds: 500);

/// Вход → страница оболочки с приветствием поверх неё: кросс-фейд [entryToWelcomeFade] (`brand_motion.dart`); приветствие уходит в карточку
/// «Обзора» схлопыванием, а не растворением.

/// Заставка → «Обзор» (пользователь уже вошёл): заставка вместе с надписью растворяется под «Обзором».
const Duration splashToHomeTransition = Duration(milliseconds: 300);

/// Переходы между экранами своего кода входа (создание, повтор, предложение Face ID, ввод): обычное плавное затухание. Морф
/// карточки в шар между ними — отдельный этап.
const Duration pinFlowTransition = Duration(milliseconds: 250);

/// Длительность [wanted] с учётом «Уменьшить движение» и флага анимаций тестов: без анимации 0.
Duration motionDuration(BuildContext context, Duration wanted) {
  final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  return (!moneyLoaderAnimationsEnabled || reduce) ? Duration.zero : wanted;
}

/// Страница с кросс-фейдом на [duration] (уже с учётом [motionDuration]); обратный переход тоже плавный.
///
/// [hold] — кросс-фейд не начинается, пока это будущее не завершится (нативная крышка приватности ещё на экране): до этого видна
/// прежняя страница, затем страница проявляется за [duration]. Ждать не дольше [holdMax] (ожидание ограничивает сам [hold]),
/// поэтому переход длится на [holdMax] дольше: прежняя страница остаётся под новой, пока идёт ожидание. Без движения
/// ([duration] нулевая) ожидания нет.
CustomTransitionPage<void> fadePage({
  required GoRouterState state,
  required Widget child,
  required Duration duration,
  Future<void>? hold,
  Duration holdMax = Duration.zero,
}) {
  final held = hold != null && duration > Duration.zero;
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: held ? duration + holdMax : duration,
    reverseTransitionDuration: duration,
    transitionsBuilder: (context, animation, secondaryAnimation, child) => held
        ? HeldFade(
            animation: animation,
            hold: hold,
            duration: duration,
            child: child,
          )
        : _routeFade(animation, child),
  );
}

Widget _routeFade(Animation<double> animation, Widget child) => FadeTransition(
  opacity: CurvedAnimation(
    parent: animation,
    curve: Curves.easeInOutCubic,
    reverseCurve: Curves.easeInOutCubic.flipped,
  ),
  child: child,
);

/// Кросс-фейд, который начинается после [hold], а не вместе с переходом маршрута. Уход страницы (обратный ход маршрута)
/// идёт обычным кросс-фейдом по анимации маршрута.
class HeldFade extends StatefulWidget {
  const HeldFade({
    super.key,
    required this.animation,
    required this.hold,
    required this.duration,
    required this.child,
  });

  final Animation<double> animation;
  final Future<void> hold;
  final Duration duration;
  final Widget child;

  @override
  State<HeldFade> createState() => _HeldFadeState();
}

class _HeldFadeState extends State<HeldFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

  @override
  void initState() {
    super.initState();
    unawaited(
      widget.hold.then((_) {
        if (mounted) unawaited(_fade.forward());
      }),
    );
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.animation,
    builder: (context, _) => widget.animation.status == AnimationStatus.reverse
        ? _routeFade(widget.animation, widget.child)
        : FadeTransition(
            opacity: CurvedAnimation(
              parent: _fade,
              curve: Curves.easeInOutCubic,
            ),
            child: widget.child,
          ),
  );
}

// ---- Этап Б2: переходы внутренних экранов и вкладок

/// Открытие внутреннего экрана: обычный сдвиг iOS с параллаксом и свайпом «назад» (его рисует `CupertinoPageTransitionsBuilder`),
/// длительности из `brand_motion.dart`. Одно место на все страницы роутера: темa подставляет его для каждой платформы.
class SlidePageTransitionsBuilder extends PageTransitionsBuilder {
  const SlidePageTransitionsBuilder();

  @override
  Duration get transitionDuration => detailPushDuration;

  @override
  Duration get reverseTransitionDuration => detailPopDuration;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => const CupertinoPageTransitionsBuilder().buildTransitions<T>(
    route,
    context,
    animation,
    secondaryAnimation,
    child,
  );
}

/// «Уменьшить движение»: вместо сдвига простое проявление на [reduceMotionPageFade], без жеста (`popGestureEnabled` у такого
/// перехода нет, возврат кнопкой «назад»).
class FadePageTransitionsBuilder extends PageTransitionsBuilder {
  const FadePageTransitionsBuilder();

  @override
  Duration get transitionDuration => reduceMotionPageFade;

  @override
  Duration get reverseTransitionDuration => reduceMotionPageFade;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(opacity: animation, child: child);
}

/// Переходы страниц для каждой платформы одним значением: сдвиг iOS или, при «Уменьшить движение», кросс-фейд.
PageTransitionsTheme appPageTransitionsTheme({required bool reduceMotion}) {
  final PageTransitionsBuilder builder = reduceMotion
      ? const FadePageTransitionsBuilder()
      : const SlidePageTransitionsBuilder();
  return PageTransitionsTheme(
    builders: {for (final p in TargetPlatform.values) p: builder},
  );
}

/// Контейнер веток нижней панели: все ветки живут, как в `IndexedStack` (видна одна, скрытые не рисуются и не тикают), но при смене
/// вкладки новая проступает над прежней за [tabSwitchFade]. Прежняя остаётся непрозрачной под ней, поэтому провала яркости в
/// середине нет; нажатия получает только новая. Без движения (флаг тестов, «Уменьшить движение») смена мгновенная.
class TabCrossFade extends StatefulWidget {
  const TabCrossFade({
    super.key,
    required this.currentIndex,
    required this.children,
  });

  final int currentIndex;
  final List<Widget> children;

  @override
  State<TabCrossFade> createState() => _TabCrossFadeState();
}

class _TabCrossFadeState extends State<TabCrossFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1,
  );
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _controller,
    curve: tabSwitchCurve,
  );
  int? _previous;

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(TabCrossFade old) {
    super.didUpdateWidget(old);
    if (old.currentIndex == widget.currentIndex) return;
    final duration = motionDuration(context, tabSwitchFade);
    if (duration == Duration.zero) {
      _previous = null;
      _controller.value = 1;
      return;
    }
    _previous = old.currentIndex;
    _controller.duration = duration;
    _controller.forward(from: 0).whenComplete(() {
      if (mounted) setState(() => _previous = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.currentIndex;
    // новая вкладка рисуется последней: она проступает над прежней
    final order = [
      for (var i = 0; i < widget.children.length; i++)
        if (i != current) i,
      current,
    ];
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final i in order)
          KeyedSubtree(
            key: ValueKey<int>(i),
            child: Offstage(
              offstage: i != current && i != _previous,
              child: TickerMode(
                enabled: i == current || i == _previous,
                child: IgnorePointer(
                  ignoring: i != current,
                  child: FadeTransition(
                    opacity: i == current && _previous != null
                        ? _curved
                        : const AlwaysStoppedAnimation<double>(1),
                    child: widget.children[i],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
