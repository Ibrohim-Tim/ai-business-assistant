import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'money_loader.dart';
import 'theme.dart';

/// Серые заглушки с бегущей светлой полосой (shimmer) на месте содержимого, которое ещё грузится. Только чистый Flutter.
/// Полная картина в README, раздел «Заглушки загрузки».

/// Период одного прохода полосы слева направо.
const Duration skeletonPeriod = Duration(milliseconds: 1400);

/// Ширина полосы в долях ширины области.
const double skeletonStripeFraction = 0.45;

/// Непрозрачность полосы в самой яркой точке задаёт палитра темы ([AppPalette.skeletonHighlightAlpha]): на светлой 0,6 (цвет полосы —
/// `surface`, контраст с серым блоком небольшой), на тёмной 0,1 (светлая полоса едва заметна, иначе блоки «вспыхивают»).

/// Радиус серых полос текста и радиус серых областей (график, таблица).
const double skeletonBarRadius = 8;
const double skeletonAreaRadius = 12;

/// Предел роста высоты полос текста при крупном шрифте (реальные карточки растут вместе с текстом, но не дальше).
const double skeletonMaxTextScale = 2.0;

/// Доля прохода (0 — полоса целиком слева за краем, до 1 — целиком справа) через [elapsed] после первого кадра.
double skeletonProgressAt(Duration elapsed) {
  final period = skeletonPeriod.inMicroseconds;
  return (elapsed.inMicroseconds % period) / period;
}

/// Левый край полосы в области шириной [width] при доле прохода [progress]: от `-ширина полосы` (полоса за левым краем) до [width]
/// (за правым).
double skeletonStripeLeft(double progress, double width) {
  final stripe = width * skeletonStripeFraction;
  return -stripe + (width + stripe) * progress;
}

/// Рисует светлую полосу поверх всей области заглушки. Цвет полосы — `surface` темы с прозрачностью, поэтому на фоне карточки
/// (тот же `surface`) её не видно, а на серых блоках она осветляет их.
class SkeletonShimmerPainter extends CustomPainter {
  SkeletonShimmerPainter({required this.progress, required this.highlight})
    : super(repaint: progress);

  /// Доля прохода от 0 до 1 ([skeletonProgressAt]).
  final ValueListenable<double> progress;
  final Color highlight;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final stripe = Rect.fromLTWH(
      skeletonStripeLeft(progress.value, size.width),
      0,
      size.width * skeletonStripeFraction,
      size.height,
    );
    final clear = highlight.withValues(alpha: 0);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(colors: [clear, highlight, clear])
            .createShader(stripe),
    );
  }

  @override
  bool shouldRepaint(SkeletonShimmerPainter old) =>
      old.progress != progress || old.highlight != highlight;
}

/// Заглушка загрузки: [child] (серые блоки [SkeletonBar]) с полосой поверх. Для чтения с экрана одна подпись [moneyLoaderLabel] на
/// весь блок, рисунок вне семантики. Полоса идёт, пока экран виден; при «Уменьшить движение» (`MediaQuery.disableAnimations`) и при
/// выключенной настройке [moneyLoaderAnimationsEnabled] (её же выключают тесты) тикера нет, блоки стоят серыми. Один тикер на
/// заглушку, рисунок в `RepaintBoundary`. Как и у `MoneyLoader`, полоса ВСЕГДА стартует у левого края: время идёт от первого тика
/// собственного тикера, а не от часов кадров (долгий первый кадр и глушение тикера скрытой вкладкой фазу не сдвигают).
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, required this.child});

  final Widget child;

  @override
  State<Skeleton> createState() => SkeletonState();
}

@visibleForTesting
class SkeletonState extends State<Skeleton> with TickerProviderStateMixin {
  Ticker? _ticker;
  final ValueNotifier<double> _progress = ValueNotifier(0);
  Duration? _origin;
  bool _tickerEnabled = true;

  /// Доля прохода сейчас (для тестов).
  @visibleForTesting
  double get progress => _progress.value;

  /// Идёт ли полоса (есть ли тикер).
  @visibleForTesting
  bool get animating => _ticker != null;

  bool get _animate =>
      moneyLoaderAnimationsEnabled && !MediaQuery.disableAnimationsOf(context);

  void _onTick(Duration elapsed) {
    _origin ??= elapsed;
    _progress.value = skeletonProgressAt(elapsed - _origin!);
  }

  void _restart() {
    _origin = null;
    _progress.value = 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final want = _animate;
    if (want && _ticker == null) {
      _restart();
      _ticker = createTicker(_onTick)..start();
    } else if (!want && _ticker != null) {
      _ticker!.dispose();
      _ticker = null;
      _restart();
    }
    // тикер был заглушен (вкладка или экран скрыты) и снова включён: полоса снова с левого края
    final enabled = TickerMode.valuesOf(context).enabled;
    if (enabled && !_tickerEnabled) _restart();
    _tickerEnabled = enabled;
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final highlight = palette.skeletonHighlight.withValues(
      alpha: palette.skeletonHighlightAlpha,
    );
    return Semantics(
      label: moneyLoaderLabel,
      container: true,
      excludeSemantics: true,
      child: RepaintBoundary(
        child: CustomPaint(
          foregroundPainter: _ticker == null
              ? null
              : SkeletonShimmerPainter(
                  progress: _progress,
                  highlight: highlight,
                ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Множитель высоты полос текста для крупного шрифта (не больше [skeletonMaxTextScale]).
double skeletonTextScale(BuildContext context) =>
    math.min(MediaQuery.textScalerOf(context).scale(1.0), skeletonMaxTextScale);

/// Серый блок заглушки: полоса текста (высота растёт вместе с крупным шрифтом, `scaled`) или область под график и таблицу
/// (высота фиксирована). Цвет из темы (`surfaceContainerHighest`). Ширина — доля ширины родителя.
class SkeletonBar extends StatelessWidget {
  const SkeletonBar({
    super.key,
    required this.height,
    this.widthFactor = 1,
    this.radius = skeletonBarRadius,
    this.scaled = true,
  });

  /// Область под график или таблицу: радиус 12, высота не зависит от шрифта.
  const SkeletonBar.area({super.key, required this.height})
    : widthFactor = 1,
      radius = skeletonAreaRadius,
      scaled = false;

  final double height;
  final double widthFactor;
  final double radius;
  final bool scaled;

  @override
  Widget build(BuildContext context) {
    final box = Container(
      height: scaled ? height * skeletonTextScale(context) : height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
    if (widthFactor >= 1) return box;
    return Align(
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(widthFactor: widthFactor, child: box),
    );
  }
}

/// Карточка-оболочка заглушки: та же заливка, рамка и радиус, что у настоящей карточки ([cardDecoration]), внутри [Skeleton].
/// [key] ставится на саму карточку (по нему тесты и сквозные проверки ждут загрузку).
class SkeletonCard extends StatelessWidget {
  const SkeletonCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(screenPadding),
    decoration: cardDecoration(context),
    child: Skeleton(child: child),
  );
}
