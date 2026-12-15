import 'package:flutter/material.dart';

import '../brand/brand_motion.dart';
import '../brand_transitions.dart' show motionDuration;

/// Появление и переход графика (этап Б3): одна обёртка на столбцы, линии и прогноз. [builder] получает ход рисования от 0 до 1:
/// при первом показе он идёт за [chartAppearDuration] по [chartAppearCurve], а при смене [dataKey] (другой период, другие данные)
/// начинается заново за [chartMorphDuration]. Пока значение [dataKey] то же, ничего не перезапускается (обновление с теми же
/// данными график не дёргает). Без движения (флаг тестов, «Уменьшить движение») ход всегда 1: график сразу в конечном виде.
class ChartMotion extends StatefulWidget {
  const ChartMotion({super.key, required this.dataKey, required this.builder});

  /// Что считается «теми же данными»: равные значения не перезапускают рисование.
  final Object? dataKey;
  final Widget Function(BuildContext context, double progress) builder;

  @override
  State<ChartMotion> createState() => _ChartMotionState();
}

class _ChartMotionState extends State<ChartMotion>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  bool _started = false;

  Curve _curve = chartAppearCurve;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _run(chartAppearDuration, chartAppearCurve);
  }

  @override
  void didUpdateWidget(ChartMotion old) {
    super.didUpdateWidget(old);
    if (old.dataKey != widget.dataKey) {
      _run(chartMorphDuration, chartMorphCurve);
    }
  }

  void _run(Duration wanted, Curve curve) {
    final duration = motionDuration(context, wanted);
    _curve = curve;
    if (duration == Duration.zero) {
      _controller.value = 1;
      return;
    }
    _controller.duration = duration;
    _controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, _) =>
        widget.builder(context, _curve.transform(_controller.value)),
  );
}

/// Область, открытая на ходе [progress] при выводе слева направо: от левого края [plot] на долю [progress] его ширины (с запасом
/// на толщину линии и точки по краям). При ходе 1 открыт весь холст, чтобы подписи и точки у самого края не обрезались.
Rect leftToRightReveal(Rect plot, double progress, Size canvas) {
  if (progress >= 1) return Offset.zero & canvas;
  const margin = 8.0;
  return Rect.fromLTRB(
    0,
    0,
    plot.left - margin + (plot.width + 2 * margin) * progress,
    canvas.height,
  );
}
