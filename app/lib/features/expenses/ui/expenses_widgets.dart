import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart' hide Text;

import 'package:go_router/go_router.dart';

import '../../../app/router.dart' show chartsExpensesPath, homeExpensesPath;
import '../../../app/brand/brand_motion.dart';
import '../../../app/brand_transitions.dart' show motionDuration;
import '../../../app/theme.dart';
import '../../charts/ui/chart_colors.dart';
import '../../../app/ui/detail_page.dart' show DetailBack, moreBack;
import '../../../app/ui/option_switch.dart' show isLargeText;
import '../data/expenses_models.dart';

/// Цвет статьи по рангу (ранг приходит с сервера: самая крупная статья 0). Дальше шести цветов палитры круг не нужен: сервер сворачивает
/// остальное в «Остальное».
Color categoryColor(BuildContext context, int rank) {
  final palette = context.chartColors.categories;
  return palette[rank % palette.length];
}

/// Кольцо долей: сегменты по `share_bps` в порядке строк, цвета по рангу, «Остальное» цветом [ChartPalette.otherCategory]. Рисунок для
/// чтения с экрана не нужен: смысл несут список под ним и подпись `speech_text`.
///
/// Движение (этап Б3): при первом показе круг рисуется по дуге от нуля за [chartAppearDuration]; при смене долей («Месяц / Год /
/// Всё») сегменты за [chartMorphDuration] перетекают из показанных значений в новые (если смена застала движение на середине,
/// начало берётся из того, что нарисовано сейчас); сумма в центре меняется перекрёстным затуханием, когда меняется [centerKey].
/// Без движения (флаг тестов, «Уменьшить движение») круг сразу в конечном виде.
class ExpensesDonut extends StatefulWidget {
  const ExpensesDonut({
    super.key,
    required this.categories,
    required this.other,
    required this.size,
    required this.center,
    this.centerKey,
  });

  final List<ExpenseCategoryRow> categories;
  final ExpenseOther? other;
  final double size;
  final Widget center;

  /// Что считается тем же центром: пока ключ тот же, центр обновляется на месте, при другом ключе прежний растворяется.
  final Object? centerKey;

  @override
  State<ExpensesDonut> createState() => _ExpensesDonutState();
}

class _ExpensesDonutState extends State<ExpensesDonut>
    with TickerProviderStateMixin {
  late final AnimationController _appear = AnimationController(vsync: this);
  late final AnimationController _morph = AnimationController(vsync: this);
  late final CurvedAnimation _appearCurved = CurvedAnimation(
    parent: _appear,
    curve: chartAppearCurve,
  );
  late final CurvedAnimation _morphCurved = CurvedAnimation(
    parent: _morph,
    curve: chartMorphCurve,
  );

  List<double> _from = const [];
  List<double> _to = const [];
  List<Color> _fromColors = const [];
  List<Color> _toColors = const [];
  bool _started = false;

  List<int> _shares() => [
    for (final c in widget.categories) c.shareBps,
    if (widget.other != null) widget.other!.shareBps,
  ];

  List<Color> _colors(BuildContext context) => [
    for (final c in widget.categories) categoryColor(context, c.colorRank),
    if (widget.other != null) context.chartColors.otherCategory,
  ];

  @override
  void dispose() {
    _appearCurved.dispose();
    _morphCurved.dispose();
    _appear.dispose();
    _morph.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final colors = _colors(context);
    if (!_started) {
      _started = true;
      _to = donutFractions(_shares());
      _from = _to;
      _toColors = colors;
      _fromColors = colors;
      final duration = motionDuration(context, chartAppearDuration);
      if (duration == Duration.zero) {
        _appear.value = 1;
      } else {
        _appear.duration = duration;
        _appear.forward(from: 0);
      }
      _morph.value = 1;
    } else {
      // смена темы меняет только цвета: без перетекания
      _toColors = colors;
      if (!_morph.isAnimating) _fromColors = colors;
    }
  }

  @override
  void didUpdateWidget(ExpensesDonut old) {
    super.didUpdateWidget(old);
    final next = donutFractions(_shares());
    final colors = _colors(context);
    if (listEquals(next, _to) && listEquals(colors, _toColors)) return;
    // начало перетекания: то, что нарисовано сейчас
    _from = _shownFractions();
    _fromColors = _shownColors();
    _to = next;
    _toColors = colors;
    final duration = motionDuration(context, chartMorphDuration);
    if (duration == Duration.zero) {
      _morph.value = 1;
      _from = _to;
      _fromColors = _toColors;
      return;
    }
    _morph.duration = duration;
    _morph.forward(from: 0);
  }

  List<double> _shownFractions() =>
      lerpFractions(_from, _to, _morphCurved.value);

  List<Color> _shownColors() =>
      lerpColors(_fromColors, _toColors, _morphCurved.value);

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final duration = motionDuration(context, chartMorphDuration);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          ExcludeSemantics(
            child: AnimatedBuilder(
              animation: Listenable.merge([_appearCurved, _morphCurved]),
              builder: (context, _) => RepaintBoundary(
                child: CustomPaint(
                  size: Size.square(size),
                  painter: DonutPainter(
                    fractions: _shownFractions(),
                    colors: _shownColors(),
                    progress: _appearCurved.value,
                    track: context.chartColors.grid,
                    gap: context.chartColors.segmentGap,
                    background: context.palette.card,
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(size * 0.2),
            child: AnimatedSwitcher(
              duration: duration,
              child: KeyedSubtree(
                key: ValueKey<Object?>(widget.centerKey),
                child: widget.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Доли сегментов как части целого (сумма 1): отрицательные считаются нулями; пустой ряд и нулевая сумма дают пустой список (рисуется
/// только дорожка).
List<double> donutFractions(List<int> shares) {
  final total = shares.fold<int>(0, (a, b) => a + math.max(b, 0));
  if (total <= 0) return const [];
  return [for (final s in shares) math.max(s, 0) / total];
}

/// Промежуточные доли между [a] и [b] на ходе [t]: нехватающие сегменты короткого ряда считаются нулями, поэтому лишний сегмент
/// вырастает из нуля, а исчезающий сжимается в ноль. Пустой ряд (нет данных) растёт из пустого кольца.
List<double> lerpFractions(List<double> a, List<double> b, double t) {
  if (t >= 1) return b;
  if (t <= 0) return a;
  final n = math.max(a.length, b.length);
  return [
    for (var i = 0; i < n; i++)
      (i < a.length ? a[i] : 0.0) +
          ((i < b.length ? b[i] : 0.0) - (i < a.length ? a[i] : 0.0)) * t,
  ];
}

/// Цвета сегментов на ходе [t]: у недостающего сегмента берётся цвет второго ряда, чтобы вырастающий сегмент был своего цвета с первого кадра.
List<Color> lerpColors(List<Color> a, List<Color> b, double t) {
  if (t >= 1) return b;
  if (t <= 0) return a;
  final n = math.max(a.length, b.length);
  return [
    for (var i = 0; i < n; i++)
      Color.lerp(i < a.length ? a[i] : b[i], i < b.length ? b[i] : a[i], t)!,
  ];
}

/// Рисует кольцо: сегмент на долю, между сегментами зазор цветом карточки. Доли не меньше нуля; пустое кольцо рисует только дорожку.
/// [progress] от 0 до 1 открывает кольцо по дуге от начала (сверху по часовой стрелке): при 0 видна одна дорожка.
class DonutPainter extends CustomPainter {
  DonutPainter({
    required this.fractions,
    required this.colors,
    required this.track,
    required this.gap,
    required this.background,
    this.progress = 1,
  });

  /// Доли сегментов, сумма 1 (`donutFractions`); пустой список — одна дорожка.
  final List<double> fractions;
  final List<Color> colors;
  final Color track;
  final double gap;
  final Color background;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.14;
    final rect = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      size.width - stroke,
      size.height - stroke,
    );
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = track;
    canvas.drawArc(rect, 0, 2 * math.pi, false, base);
    if (fractions.isEmpty) return;
    final reveal = 2 * math.pi * progress.clamp(0.0, 1.0);
    var start = -math.pi / 2;
    var drawn = 0.0;
    for (var i = 0; i < fractions.length; i++) {
      final f = fractions[i];
      if (f <= 0) continue;
      final full = 2 * math.pi * f;
      final sweep = math.min(full, reveal - drawn);
      if (sweep <= 0) break;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = colors[i];
      canvas.drawArc(rect, start, sweep, false, paint);
      start += full;
      drawn += full;
    }
    if (gap > 0 && fractions.where((f) => f > 0).length > 1) {
      var edge = -math.pi / 2;
      var offset = 0.0;
      final cut = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke + 2
        ..color = background;
      for (final f in fractions) {
        if (f <= 0) continue;
        // зазор стоит на начале сегмента и виден, только когда дуга до него уже открыта
        if (offset <= reveal) {
          canvas.drawArc(
            rect,
            edge - gap / size.width,
            gap * 2 / size.width,
            false,
            cut,
          );
        }
        edge += 2 * math.pi * f;
        offset += 2 * math.pi * f;
      }
    }
  }

  @override
  bool shouldRepaint(DonutPainter old) =>
      old.progress != progress ||
      !listEquals(old.fractions, fractions) ||
      !listEquals(old.colors, colors) ||
      old.track != track ||
      old.gap != gap ||
      old.background != background;
}

/// Строка «слева название, справа сумма»: при крупном шрифте сумма не помещается рядом и ложится под название.
class SplitRow extends StatelessWidget {
  const SplitRow({
    super.key,
    required this.left,
    required this.right,
    this.rightStart = 0,
  });

  final Widget left;
  final Widget right;

  /// Отступ суммы слева в вертикальной раскладке (под текстом названия, а не под значком).
  final double rightStart;

  @override
  Widget build(BuildContext context) {
    if (isLargeText(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          left,
          const SizedBox(height: 4),
          Padding(
            padding: EdgeInsets.only(left: rightStart),
            child: right,
          ),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: left),
        const SizedBox(width: 8),
        right,
      ],
    );
  }
}

/// Путь экрана «Расходы», под которым лежат статья и «Требует проверки»: у самого экрана это его путь, у статьи и проверки путь без
/// последнего сегмента. Экраны одни и те же из «Ещё» и из подробностей расходов на «Графиках» и «Обзоре»; корень берётся из адреса.
String expensesBaseOf(BuildContext context, {required bool isRoot}) {
  final path = GoRouterState.of(context).uri.path;
  return isRoot ? path : path.substring(0, path.lastIndexOf('/'));
}

/// Кнопка «назад» экрана «Расходы» по корню: из «Ещё» ведёт в «Ещё», из подробностей расходов на «Графиках» и «Обзоре» к ним же.
DetailBack expensesRootBack(String base) {
  if (base.startsWith('/charts/')) {
    return const DetailBack(
      label: 'Расходы по статьям',
      semanticLabel: 'Назад к расходам по статьям',
      fallbackPath: chartsExpensesPath,
    );
  }
  if (base.startsWith('/home/')) {
    return const DetailBack(
      label: 'Расходы по статьям',
      semanticLabel: 'Назад к расходам по статьям',
      fallbackPath: homeExpensesPath,
    );
  }
  return moreBack;
}

/// «Назад» из статьи и «Требует проверки» к экрану «Расходы» по корню [base].
DetailBack expensesChildBack(String base) => DetailBack(
  label: 'Расходы',
  semanticLabel: 'Назад к расходам',
  fallbackPath: base,
);
