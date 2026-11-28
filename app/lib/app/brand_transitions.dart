import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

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
