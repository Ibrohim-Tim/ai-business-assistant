import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart' show HapticFeedback;

import 'money_loader.dart';

/// Подпись кружка, пока идёт обновление (одна на весь кружок, рисунок внутри вне семантики).
const String pullRefreshLabel = 'Обновление';

/// Действие для VoiceOver: запустить обновление без жеста вытягивания.
const String pullRefreshActionLabel = 'Обновить';

/// Диаметр кружка и отступ его верха при полном вытягивании.
const double pullCircleSize = 48;
const double pullCircleTop = 8;

/// Доля высоты списка, на которой срабатывает вытягивание: `RefreshIndicator` считает порогом 0,25 высоты списка, делённые на 1,5
/// (его внутренние `_kDragContainerExtentPercentage` и `_kDragSizeFactorLimit`), то есть одну шестую. Стрелка разворачивается
/// именно на этом ходе; тесты держат совпадение с настоящим срабатыванием жестами.
const double pullThresholdFraction = 0.25 / 1.5;

/// Как долго кружок гаснет после конца обновления и как быстро разворачивается стрелка.
const Duration pullFadeOut = Duration(milliseconds: 200);
const Duration pullArrowTurn = Duration(milliseconds: 150);

/// «Потяни для обновления» с кружком вместо системного кольца. Жест и порог штатные (`RefreshIndicator.noSpinner`), своего кольца у
/// него нет, кружок рисуем сами:
///  - пока палец тянет список вниз от начала (до порога), сверху по центру кружок 48 pt со стрелкой ↓; он появляется сразу, а
///    прозрачность и сдвиг вниз пропорциональны ходу (ход берётся из прокрутки списка: `ScrollNotification` внутри этого виджета при
///    жесте пальцем у начала списка, как считает и `RefreshIndicator`), на пороге стрелка разворачивается в ↑ (короткий поворот) и
///    срабатывает `selectionClick`, один раз за пересечение; вернули палец выше порога — стрелка поворачивается обратно;
///  - отпустили за порогом: стрелка заменяется на [MoneyLoader], список остаётся на месте, данные не пропадают; когда обновление
///    закончилось, кружок плавно гаснет;
///  - отпустили до порога (или вернули палец выше порога и отпустили): обновления нет, кружок уходит вместе со списком.
/// «Уменьшить движение»: стрелка меняется мгновенно, без гашения, [MoneyLoader] остаётся статичным ₽.
/// Для VoiceOver у списка действие [pullRefreshActionLabel], пока идёт обновление, одна подпись [pullRefreshLabel].
///
/// НЕЛЬЗЯ прятать кольцо `RefreshIndicator` прозрачным цветом (`color: Colors.transparent`): при цвете с нулевой непрозрачностью он
/// считает порог достигнутым уже на первом сдвиге у начала списка, и на iOS (отскок) обновление запускается от любой прокрутки
/// вниз от начала (ошибка найдена 2026-11-16, регрессионные тесты `pull_to_refresh_test.dart` и тесты прокрутки экранов).
class PullToRefresh extends StatefulWidget {
  const PullToRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
  });

  final Future<void> Function() onRefresh;
  final Widget child;

  @override
  State<PullToRefresh> createState() => _PullToRefreshState();
}

enum _Phase { idle, pulling, refreshing, closing }

class _PullToRefreshState extends State<PullToRefresh> {
  static final CustomSemanticsAction _action = CustomSemanticsAction(
    label: pullRefreshActionLabel,
  );

  /// Ход вытягивания в pt (сколько списка вытянуто вниз от начала), от него зависят прозрачность и сдвиг кружка.
  final ValueNotifier<double> _pull = ValueNotifier(0);

  _Phase _phase = _Phase.idle;

  /// Ход считается: жест начался пальцем у начала списка и ещё не закончился (после отпускания до порога ход идёт, пока список
  /// не вернётся).
  bool _tracking = false;

  /// Палец на экране.
  bool _fingerDown = false;

  /// Накопленный ход (как `_dragOffset` у `RefreshIndicator`).
  double _drag = 0;

  /// Порог в pt для текущего списка.
  double _threshold = 100;

  /// Ход дошёл до порога (стрелка ↑); пока палец на экране может меняться, после отпускания замирает.
  bool _past = false;

  /// Палец отпущен до порога, хотя `RefreshIndicator` мог успеть взвестись раньше (дотянули, потом вернули выше порога): его
  /// вызов `onRefresh` пропускаем, как и обещает стрелка ↓. Вызов без жеста (программный `show()`, действие VoiceOver) не трогаем.
  bool _skipIndicator = false;

  /// Обновление запущено (выполняется `onRefresh`).
  bool _running = false;

  @override
  void dispose() {
    _pull.dispose();
    super.dispose();
  }

  /// `setState`, безопасный и посреди расчёта кадра: уведомления о прокрутке иногда приходят из раскладки.
  void _update(VoidCallback change) {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      change();
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(change);
    }
  }

  void _setPhase(_Phase phase) {
    if (_phase == phase) return;
    _update(() => _phase = phase);
  }

  void _reset() {
    _tracking = false;
    _fingerDown = false;
    _drag = 0;
    _pull.value = 0;
    if (_past) _update(() => _past = false);
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    if (_phase == _Phase.refreshing || _phase == _Phase.closing) return false;
    if (n is ScrollStartNotification) {
      if (n.dragDetails != null &&
          n.metrics.extentBefore == 0 &&
          n.metrics.axisDirection == AxisDirection.down) {
        _tracking = true;
        _fingerDown = true;
        _drag = 0;
        _pull.value = 0;
        _past = false;
        _skipIndicator = false;
        _setPhase(_Phase.pulling);
      }
      return false;
    }
    if (!_tracking) return false;
    if (n is ScrollUpdateNotification) {
      // как у RefreshIndicator: ход копится за весь жест от начала списка (прокрутили вниз и вернули — считается от точки старта)
      _drag -= n.scrollDelta ?? 0;
      _moved(n.metrics, fingerDown: n.dragDetails != null);
    } else if (n is OverscrollNotification) {
      _drag -= n.overscroll;
      _moved(n.metrics, fingerDown: n.dragDetails != null);
    } else if (n is ScrollEndNotification) {
      if (_fingerDown) _release();
      if (_phase == _Phase.pulling) _cancel();
    }
    return false;
  }

  /// Ход изменился. Пока палец на экране, обновляются порог и стрелка; когда палец ушёл, ход только следует за возвратом списка.
  void _moved(ScrollMetrics metrics, {required bool fingerDown}) {
    _threshold = metrics.viewportDimension * pullThresholdFraction;
    final pull = math.max(0.0, _drag);
    if (fingerDown) {
      final past = pull >= _threshold;
      if (past != _past) {
        _update(() => _past = past);
        if (past) unawaited(HapticFeedback.selectionClick());
      }
    } else if (_fingerDown) {
      _release();
      if (_phase != _Phase.pulling) return;
    }
    _pull.value = pull;
  }

  /// Палец ушёл: за порогом обновление запускается (кружок сразу с индикатором, ход замирает), до порога кружок уходит с ходом.
  void _release() {
    _fingerDown = false;
    _skipIndicator = !_past;
    if (_past) {
      _tracking = false;
      _pull.value = _threshold;
      _setPhase(_Phase.refreshing);
    }
  }

  /// Жест оборвался (список прокрутили, палец ушёл до порога и список вернулся): кружка нет.
  void _cancel() {
    _reset();
    _setPhase(_Phase.idle);
  }

  /// Вызывает `RefreshIndicator` после отпускания за своим порогом. Если стрелка к отпусканию уже вернулась (палец вернули выше
  /// порога), обновления нет, как и показывает стрелка.
  Future<void> _onIndicator() async {
    if (_skipIndicator) {
      _skipIndicator = false;
      return;
    }
    await _refresh();
  }

  /// Для VoiceOver: обновить без жеста.
  void _onAction() {
    if (_phase == _Phase.idle) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (_running) return;
    _running = true;
    _reset();
    _pull.value = _threshold;
    _setPhase(_Phase.refreshing);
    try {
      await widget.onRefresh();
    } finally {
      _running = false;
      if (mounted) _finish();
    }
  }

  void _finish() {
    // «Уменьшить движение»: без гашения
    _setPhase(
      MediaQuery.disableAnimationsOf(context) ? _Phase.idle : _Phase.closing,
    );
  }

  /// `RefreshIndicator` отменил жест, а мы уже показали индикатор (пороги разошлись на волосок): кружок убираем.
  void _onStatus(RefreshIndicatorStatus? status) {
    if (status == RefreshIndicatorStatus.canceled &&
        _phase == _Phase.refreshing &&
        !_running) {
      _reset();
      _setPhase(_Phase.idle);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      customSemanticsActions: {_action: _onAction},
      child: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: RefreshIndicator.noSpinner(
              onRefresh: _onIndicator,
              onStatusChange: _onStatus,
              child: widget.child,
            ),
          ),
          if (_phase != _Phase.idle)
            ValueListenableBuilder<double>(
              valueListenable: _pull,
              builder: (context, pull, _) {
                if (_phase == _Phase.pulling && pull <= 0) {
                  return const SizedBox.shrink();
                }
                final progress = _phase == _Phase.pulling
                    ? (pull / _threshold).clamp(0.0, 1.0)
                    : 1.0;
                return Positioned(
                  top:
                      pullCircleTop -
                      (1 - progress) * (pullCircleSize + pullCircleTop),
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: Center(
                      child: AnimatedOpacity(
                        opacity: _phase == _Phase.closing ? 0 : progress,
                        duration: _phase == _Phase.closing && !reduce
                            ? pullFadeOut
                            : Duration.zero,
                        onEnd: () {
                          if (_phase == _Phase.closing) _setPhase(_Phase.idle);
                        },
                        child: _PullCircle(
                          key: const Key('pull-refresh-circle'),
                          refreshing: _phase != _Phase.pulling,
                          armed: _past,
                          reduceMotion: reduce,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// Белый кружок: стрелка ↓ (↑ за порогом) при вытягивании, [MoneyLoader] при обновлении. Подложка нужна, чтобы кружок не сливался
/// с текстом под ним. Для чтения с экрана: при вытягивании ничего, при обновлении одна подпись [pullRefreshLabel].
class _PullCircle extends StatelessWidget {
  const _PullCircle({
    super.key,
    required this.refreshing,
    required this.armed,
    required this.reduceMotion,
  });

  final bool refreshing;
  final bool armed;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final circle = Material(
      color: theme.colorScheme.surface,
      elevation: 2,
      shape: const CircleBorder(),
      child: SizedBox.square(
        dimension: pullCircleSize,
        child: Center(
          child: refreshing
              ? const ExcludeSemantics(
                  child: MoneyLoader.pull(key: Key('pull-refresh-loader')),
                )
              : AnimatedRotation(
                  key: const Key('pull-refresh-arrow'),
                  turns: armed ? 0.5 : 0,
                  duration: reduceMotion ? Duration.zero : pullArrowTurn,
                  child: Icon(
                    Icons.arrow_downward_rounded,
                    size: 24,
                    color: theme.colorScheme.primary,
                  ),
                ),
        ),
      ),
    );
    if (!refreshing) return ExcludeSemantics(child: circle);
    return Semantics(
      label: pullRefreshLabel,
      liveRegion: true,
      excludeSemantics: true,
      child: circle,
    );
  }
}
