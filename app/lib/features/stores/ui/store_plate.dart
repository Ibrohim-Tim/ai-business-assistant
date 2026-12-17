import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

import '../../../app/brand/brand_motion.dart'
    show
        collapseCardHeight,
        collapseEdgeBase,
        collapseEdgeStrength,
        collapseSpringDamping,
        collapseSpringOmega;
import '../../../app/brand/collapse_form.dart';
import '../../../app/brand/glow_backdrop.dart';
import '../../../app/masked_text.dart';
import '../../../app/theme.dart';
import '../data/stores_models.dart';
import '../domain/store_selection.dart';

/// Высота закрытой плашки.
const double storePlateHeight = 44;
const double storePlateRadius = 22;
const double storeRowHeight = 44;

/// Затухание пружины при закрытии: слабее, чем при открытии ([collapseSpringDamping]), почти без отскока.
const double storePlateCloseDamping = 0.85;

/// Прозрачность белого у закрытого магазина (приглушён, но текст читается: контраст проверяет `store_plate_contrast_test`).
const double storeMutedAlpha = 0.8;

/// Свет движения плашки (открытие и закрытие одинаково) рисует та же `paintCollapseForm`, что и форму карточки «Обзора»: ореол оранжевого
/// по краю (яркость по тем же формулам, что у карточки, размер по высоте плашки) без кромки поверх формы; своих констант яркости света у плашки нет.
/// Здесь только ход интенсивности (максимум [storeGlowPeakIntensity], как у ореола карточки на её размере): он задан ходом движения по ВРЕМЕНИ, а не положением пружины: в начале хода света нет, он нарастает,
/// достигает максимума к [storeGlowPeakAt] хода (перелёт и «успокоение» пружины) и к концу гаснет.
const double storeGlowPeakAt = 0.65;

/// Интенсивность света плашки на пике хода: та же, что у ореола карточки «Обзора» после посадки на свой размер (доля пути 1:
/// `edgeIntensityAt` = [collapseEdgeBase] × [collapseEdgeStrength]), а не пик схлопывания формы размером с экран ([collapseEdgeStrength]).
const double storeGlowPeakIntensity = collapseEdgeBase * collapseEdgeStrength;

/// Нижняя граница масштаба размера ореола: у закрытой плашки (44 pt) пропорция к карточке дала бы 0,28, и свет почти пропал бы.
const double storeHaloMinScale = 0.35;

/// Масштаб размера ореола (размытие и распространение, яркость не меняется) для формы высотой [height]: пропорционально высоте карточки
/// «Обзора» ([collapseCardHeight], на ней 1 и прежние значения), не меньше [storeHaloMinScale] и не больше 1.
double storeHaloScale(double height) =>
    (height / collapseCardHeight).clamp(storeHaloMinScale, 1.0);

/// Свечения плашки: синее внизу слева, бирюзовое вверху справа (та же краска, что у карточки компании). Яркость и размер подобраны
/// так, чтобы белый текст и мятная «Готово» держали 4,5:1 (`store_plate_contrast_test`): при яркости синего 0,6 и размере 0,75 ширины
/// подпись закрытой плашки (44 pt высотой) выходила на 4,18:1, а «Готово» на синем свечении на 3,58:1.
const List<GlowSpec> storePlateGlows = [
  GlowSpec(BrandColors.glowTeal, 0.9, 0.05, 0.5, 0.15),
  GlowSpec(BrandColors.glowBlue, 0.10, 0.95, 0.55, 0.45),
];

/// Плашка выбора магазинов: закрытая — градиент и свечения как у карточки компании, подпись и шеврон; открытая растёт вниз пружиной и
/// показывает строки «Все магазины» и по строке на магазин с отметкой, статусом и кнопкой «Готово». Выбор применяется по «Готово» или
/// при закрытии плашки нажатием на неё, а не при каждом нажатии: отчёты за время выбора не перезагружаются. Пока идёт движение, по краю
/// горит оранжевая кромка; при «Уменьшить движение» плашка меняется за 150 мс без пружины и кромки.
class StorePlate extends StatefulWidget {
  const StorePlate({
    super.key,
    required this.dims,
    required this.applied,
    required this.onApply,
  });

  final Dimensions dims;

  /// Применённый выбор: пустой набор — все магазины.
  final Set<String> applied;

  /// Вызывается с выбором в применяемом виде ([normalizeSelection]) только когда он изменился.
  final ValueChanged<Set<String>> onApply;

  @override
  State<StorePlate> createState() => _StorePlateState();
}

class _StorePlateState extends State<StorePlate> with TickerProviderStateMixin {
  late final AnimationController _progress = AnimationController.unbounded(
    vsync: this,
  );
  // ход света: 0…1 по времени движения пружины, запускается вместе с ней (см. [storeGlowLevelAt])
  late final AnimationController _glowClock = AnimationController(vsync: this);
  bool _open = false;
  late Set<String> _draft = {...widget.applied};
  int _generation = 0;

  @override
  void dispose() {
    _glowClock.dispose();
    _progress.dispose();
    super.dispose();
  }

  bool get _reduceMotion => MediaQuery.disableAnimationsOf(context);

  void _toggle() => _open ? _close() : _openPlate();

  void _openPlate() {
    final gen = ++_generation;
    setState(() {
      _open = true;
      _draft = draftFrom(widget.dims, widget.applied);
    });
    _run(1, closing: false, gen: gen);
  }

  void _close() {
    final gen = ++_generation;
    final chosen = normalizeSelection(widget.dims, _draft);
    if (!_sameSet(chosen, widget.applied)) widget.onApply(chosen);
    setState(() => _open = false);
    _run(0, closing: true, gen: gen);
  }

  void _run(double target, {required bool closing, required int gen}) {
    if (_reduceMotion) {
      _progress
          .animateTo(
            target,
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
          )
          .then((_) => _settled(target, gen));
      return;
    }
    final spring = SpringDescription.withDampingRatio(
      mass: 1,
      stiffness: collapseSpringOmega * collapseSpringOmega,
      ratio: closing ? storePlateCloseDamping : collapseSpringDamping,
    );
    final simulation = SpringSimulation(
      spring,
      _progress.value,
      target,
      _progress.velocity,
      tolerance: const Tolerance(distance: 0.002, velocity: 0.02),
    );
    // свет идёт по времени всего движения; начатое посреди прежнего продолжает свет с той же яркости
    _glowClock
      ..duration = springDuration(simulation)
      ..forward(from: storeGlowStartFor(storeGlowLevelAt(_glowClock.value)));
    _progress.animateWith(simulation).then((_) => _settled(target, gen));
  }

  /// Движение дошло до цели: значение приводится к цели точно (пружина останавливается в пределах допуска), строки закрытой плашки
  /// убираются из дерева.
  void _settled(double target, int gen) {
    if (!mounted || gen != _generation) return;
    _progress.value = target;
  }

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.every(b.contains);

  @override
  void didUpdateWidget(StorePlate old) {
    super.didUpdateWidget(old);
    // выбор поменяли снаружи (сброс при смене клиента): закрытая плашка показывает новый выбор, открытая черновик не трогает
  }

  @override
  Widget build(BuildContext context) {
    final dims = widget.dims;
    final shown = _open ? _draft : widget.applied;
    final label = selectionLabel(dims, shown);
    return AnimatedBuilder(
      animation: _progress,
      builder: (context, _) {
        final p = _progress.value;
        final body = _open || p.abs() > 0.001 || _progress.isAnimating;
        return CustomPaint(
          key: const Key('store-plate'),
          painter: StorePlateBackgroundPainter(
            glow: StorePlateGlow(_glowClock, reduceMotion: _reduceMotion),
          ),
          child: _Reveal(
            closedHeight: storePlateHeight,
            progress: p,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(label: label, turns: p, open: _open, onTap: _toggle),
                if (body) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                    child: Column(
                      children: [
                        _StoreRow(
                          key: const Key('store-row-all'),
                          label: 'Все магазины',
                          status: null,
                          selected: isAllSelected(dims, _draft),
                          muted: false,
                          onTap: () =>
                              setState(() => _draft = toggleAll(dims, _draft)),
                        ),
                        for (final s in dims.stores)
                          _StoreRow(
                            key: Key('store-row-${s.id}'),
                            label: s.name,
                            status: storeStatus(s),
                            selected: _draft.contains(s.id),
                            muted: s.isClosed,
                            onTap: () => setState(
                              () => _draft = toggleStore(_draft, s.id),
                            ),
                          ),
                      ],
                    ),
                  ),
                  InkWell(
                    key: const Key('store-done'),
                    onTap: _close,
                    child: SizedBox(
                      height: storeRowHeight + 4,
                      child: Center(
                        child: Text(
                          'Готово',
                          mask: false,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                color: BrandColors.heroTrendUp,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.label,
    required this.turns,
    required this.open,
    required this.onTap,
  });

  final String label;

  /// Доля раскрытия (0 — закрыта, 1 — открыта): шеврон поворачивается вместе с высотой.
  final double turns;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    expanded: open,
    label: 'Магазины: $label',
    excludeSemantics: true,
    onTap: onTap,
    child: InkWell(
      key: const Key('store-filter'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(storePlateRadius),
      child: SizedBox(
        height: storePlateHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              const Icon(
                Icons.storefront_outlined,
                size: 22,
                color: BrandColors.white,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  key: const Key('store-filter-label'),
                  mask: false,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: BrandColors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Transform.rotate(
                key: const Key('store-filter-chevron'),
                angle: math.pi * turns,
                child: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 26,
                  color: BrandColors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _StoreRow extends StatelessWidget {
  const _StoreRow({
    super.key,
    required this.label,
    required this.status,
    required this.selected,
    required this.muted,
    required this.onTap,
  });

  final String label;
  final String? status;
  final bool selected;
  final bool muted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = muted
        ? BrandColors.white.withValues(alpha: storeMutedAlpha)
        : BrandColors.white;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Semantics(
        container: true,
        button: true,
        checked: selected,
        label: status == null ? label : '$label, $status',
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: BrandColors.heroTileFill,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: storeRowHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    _Check(selected: selected, ink: ink),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        label,
                        mask: false,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: ink,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (status != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        status!,
                        mask: false,
                        style: theme.textTheme.bodyMedium?.copyWith(color: ink),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Квадратная отметка: выбрано — белая заливка с галочкой, иначе контур.
class _Check extends StatelessWidget {
  const _Check({required this.selected, required this.ink});

  final bool selected;
  final Color ink;

  @override
  Widget build(BuildContext context) => Container(
    key: Key(selected ? 'store-check-on' : 'store-check-off'),
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      color: selected ? BrandColors.white : null,
      borderRadius: BorderRadius.circular(6),
      border: selected ? null : Border.all(color: ink, width: 1.5),
    ),
    child: selected
        ? const Icon(Icons.check, size: 17, color: BrandColors.gradientBottom)
        : null,
  );
}

/// Фон плашки: форма карточки «Обзора» (градиент фирменного цвета и три её свечения внутри скруглённого прямоугольника) и свет движения
/// ([glow], если есть): ореол по краю и кромка, нарисованные общей `paintCollapseForm`.
class StorePlateBackgroundPainter extends CustomPainter {
  StorePlateBackgroundPainter({this.glow}) : super(repaint: glow);

  /// Яркость света движения (0…1); тесты читают её с рисовальщика.
  final Animation<double>? glow;

  @override
  void paint(Canvas canvas, Size size) {
    // форма, ореол и кромка те же, что у карточки «Обзора» (`paintCollapseForm`); интенсивность света движения даёт [glow]
    paintCollapseForm(
      canvas,
      Offset.zero & size,
      storePlateRadius,
      gain: 1,
      edge: glow?.value ?? 0,
      specs: storePlateGlows,
      // свет только позади формы: без кромки поверх, размер ореола по высоте плашки
      rim: false,
      haloScale: storeHaloScale(size.height),
    );
  }

  @override
  bool shouldRepaint(StorePlateBackgroundPainter old) => old.glow != glow;
}

/// Яркость свечения на доле [t] (0…1) хода движения: нуль в начале и в конце, максимум при [storeGlowPeakAt], между ними плавная
/// колоколообразная кривая sin²(π·t^k), k так, чтобы вершина лежала на [storeGlowPeakAt]. Только функция доли хода: направление
/// движения, значение пружины и нажатие на неё не влияют.
double storeGlowLevelAt(double t) {
  if (t <= 0 || t >= 1) return 0;
  final k = math.log(0.5) / math.log(storeGlowPeakAt);
  final s = math.sin(math.pi * math.pow(t, k));
  return s * s;
}

/// Доля хода на растущей ветке (до максимума), где яркость равна [level]: новое движение, начатое посреди прежнего, продолжает свечение с
/// той же яркости, а не гасит его скачком. Нуль яркости даёт нуль.
double storeGlowStartFor(double level) {
  if (level <= 0) return 0;
  var lo = 0.0;
  var hi = storeGlowPeakAt;
  for (var i = 0; i < 40; i++) {
    final mid = (lo + hi) / 2;
    if (storeGlowLevelAt(mid) < level) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return (lo + hi) / 2;
}

/// Сколько длится движение [simulation] (до остановки с допуском симуляции): по нему идёт часовой ход свечения.
Duration springDuration(Simulation simulation) {
  const step = 1 / 120;
  var t = 0.0;
  while (t < 4 && !simulation.isDone(t)) {
    t += step;
  }
  return Duration(microseconds: (t * 1e6).round());
}

/// Интенсивность света как анимация: производная от часового хода [parent] (0…1 по времени движения), а не от положения пружины:
/// форма хода [storeGlowLevelAt] (0…1), умноженная на [storeGlowPeakIntensity]. Значение идёт в `paintCollapseForm` как есть. При
/// «Уменьшить движение» света нет.
class StorePlateGlow extends Animation<double>
    with AnimationWithParentMixin<double> {
  StorePlateGlow(this.parent, {required this.reduceMotion});

  @override
  final Animation<double> parent;

  final bool reduceMotion;

  @override
  double get value => reduceMotion
      ? 0
      : storeGlowLevelAt(parent.value) * storeGlowPeakIntensity;
}

/// Высота от [closedHeight] (долю [progress] 0) до естественной высоты содержимого (1): всё, что ниже, обрезается. Доля может немного
/// выйти за 0…1 (отскок пружины).
class _Reveal extends SingleChildRenderObjectWidget {
  const _Reveal({
    required this.closedHeight,
    required this.progress,
    required super.child,
  });

  final double closedHeight;
  final double progress;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReveal(closedHeight, progress);

  @override
  void updateRenderObject(BuildContext context, _RenderReveal render) => render
    ..closedHeight = closedHeight
    ..progress = progress;
}

class _RenderReveal extends RenderBox
    with RenderObjectWithChildMixin<RenderBox> {
  _RenderReveal(this._closedHeight, this._progress);

  double _closedHeight;
  double _progress;

  set closedHeight(double v) {
    if (v == _closedHeight) return;
    _closedHeight = v;
    markNeedsLayout();
  }

  set progress(double v) {
    if (v == _progress) return;
    _progress = v;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final c = child!;
    c.layout(
      BoxConstraints(
        minWidth: constraints.maxWidth,
        maxWidth: constraints.maxWidth,
      ),
      parentUsesSize: true,
    );
    final natural = math.max(c.size.height, _closedHeight);
    final h = _closedHeight + (natural - _closedHeight) * _progress;
    size = constraints.constrain(Size(constraints.maxWidth, math.max(h, 0)));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      (ctx, off) => ctx.paintChild(child!, off),
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      child!.hitTest(result, position: position);

  @override
  double computeMinIntrinsicHeight(double width) => _closedHeight;

  @override
  double computeMaxIntrinsicHeight(double width) => _closedHeight;
}
