import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../app/brand/brand_motion.dart';
import '../../../app/brand_transitions.dart' show motionDuration;
import '../../../core/format/month_grid.dart';

/// Листание месяцев по самой сетке: свайп влево открывает следующий месяц, вправо предыдущий (как стрелки). Месяц задаёт родитель
/// ([month]); при его смене, от жеста, стрелок или нажатия на срок в списке, новая сетка въезжает со стороны листания, прежняя уезжает
/// ([calendarSwipeDuration]). Жест только горизонтальный: вертикальная прокрутка страницы не затрагивается. За границу диапазона
/// ([canBack], [canForward]) не листается: сетка слегка подаётся в сторону жеста и возвращается. Без движения: мгновенно, без подачи.
class MonthSwipe extends StatefulWidget {
  const MonthSwipe({
    super.key,
    required this.month,
    required this.canBack,
    required this.canForward,
    required this.onShift,
    required this.child,
  });

  /// Месяц, который показывает [child]; по нему определяется смена и её направление.
  final YearMonth month;
  final bool canBack;
  final bool canForward;

  /// Жест попросил листать на [step] месяцев (+1 вперёд, −1 назад); вызывается только в пределах диапазона.
  final ValueChanged<int> onShift;

  /// Сетка месяца [month].
  final Widget child;

  @override
  State<MonthSwipe> createState() => _MonthSwipeState();
}

class _MonthSwipeState extends State<MonthSwipe>
    with SingleTickerProviderStateMixin {
  late final AnimationController _nudge = AnimationController(vsync: this);
  int _direction = 1;
  int _nudgeSign = 1;
  double _dragged = 0;

  @override
  void didUpdateWidget(MonthSwipe old) {
    super.didUpdateWidget(old);
    if (widget.month != old.month) {
      _direction = widget.month > old.month ? 1 : -1;
    }
  }

  @override
  void dispose() {
    _nudge.dispose();
    super.dispose();
  }

  void _end(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final far = _dragged.abs() >= calendarSwipeMinDistance;
    final fast = velocity.abs() >= calendarSwipeMinVelocity;
    if (!far && !fast) return;
    // палец влево (отрицательное смещение) листает вперёд; без смещения (бросок) решает скорость
    final signal = _dragged != 0 && far ? _dragged : velocity;
    final step = signal < 0 ? 1 : -1;
    if (step > 0 ? widget.canForward : widget.canBack) {
      widget.onShift(step);
      return;
    }
    _refuse(step);
  }

  void _refuse(int step) {
    final duration = motionDuration(context, calendarNudgeDuration);
    if (duration == Duration.zero) return;
    // подача в сторону движения содержимого: палец влево сдвигает сетку влево
    _nudgeSign = -step;
    _nudge.duration = duration;
    _nudge.forward(from: 0);
  }

  /// Переход сетки: входящая (месяц [widget.month]) идёт от края по направлению листания к центру, исходящая от центра к краю: прежний
  /// месяц раньше нового уходит влево, позже вправо. Месяц сетки берётся из её ключа.
  Widget _transition(Widget child, Animation<double> animation) {
    final shown = (child.key! as ValueKey<YearMonth>).value;
    final side = shown == widget.month
        ? _direction
        : (shown < widget.month ? -1 : 1);
    return SlideTransition(
      position: Tween<Offset>(
        begin: Offset(side.toDouble(), 0),
        end: Offset.zero,
      ).animate(animation),
      child: child,
    );
  }

  /// Высота меняется плавно (5 или 6 недель); без движения обёртки нет: `AnimatedSize` с нулевой длительностью меняет себя прямо в раскладке.
  Widget _sized(Duration duration, Widget child) => duration == Duration.zero
      ? child
      : AnimatedSize(
          duration: duration,
          curve: calendarSwipeCurve,
          alignment: Alignment.topCenter,
          child: child,
        );

  @override
  Widget build(BuildContext context) {
    final duration = motionDuration(context, calendarSwipeDuration);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) => _dragged = 0,
      onHorizontalDragUpdate: (d) => _dragged += d.delta.dx,
      onHorizontalDragEnd: _end,
      // Обрезка по внутренней области карточки (ширина виджета равна ей, высота идёт за `AnimatedSize`) и неподвижна при подаче: `Stack` сам не
      // режет сдвиг `SlideTransition` (он рисуется без переполнения раскладки), поэтому соседний месяц выходил бы за карточку на каждом сдвиге.
      child: ClipRect(
        child: AnimatedBuilder(
          animation: _nudge,
          builder: (context, child) => Transform.translate(
            offset: Offset(
              _nudge.isAnimating
                  ? _nudgeSign *
                        calendarNudgeDistance *
                        math.sin(math.pi * _nudge.value)
                  : 0,
              0,
            ),
            child: child,
          ),
          child: _sized(
            duration,
            AnimatedSwitcher(
              duration: duration,
              switchInCurve: calendarSwipeCurve,
              switchOutCurve: calendarSwipeCurve.flipped,
              // новое замыкание на каждую сборку: тогда AnimatedSwitcher заново строит переход и у уходящей сетки, когда месяц сменился
              transitionBuilder: (child, animation) =>
                  _transition(child, animation),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topCenter,
                children: [...previous, ?current],
              ),
              child: KeyedSubtree(
                key: ValueKey<YearMonth>(widget.month),
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
