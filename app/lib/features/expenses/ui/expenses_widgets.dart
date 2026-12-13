import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;

import '../../../app/masked_text.dart';

import 'package:go_router/go_router.dart';

import '../../../app/capped_scale.dart';
import '../../../app/router.dart'
    show chartsExpensesPath, homeExpensesPath, morePath;
import '../../../app/section_problem.dart';
import '../../../app/skeleton_layouts.dart';
import '../../../app/theme.dart';
import '../../../core/state/section.dart';
import '../../charts/ui/chart_colors.dart';
import '../../charts/ui/chart_details.dart' show DetailBack, DetailCard;
import '../data/expenses_models.dart';

/// Цвет статьи по рангу (ранг приходит с сервера: самая крупная статья 0). Дальше шести цветов палитры круг не нужен: сервер сворачивает
/// остальное в «Остальное».
Color categoryColor(BuildContext context, int rank) {
  final palette = context.chartColors.categories;
  return palette[rank % palette.length];
}

/// Крупный шрифт: сумма и подпись не помещаются рядом, раскладка меняется на вертикальную.
bool isLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(16) / 16 >= 1.6;

/// Тело экрана по секции: данные, данные с ошибкой обновления, ошибка, загрузка. Ничего не рисует, если секция остановлена (доступ закрыт).
Widget sectionBody<T>(
  Section<T> section, {
  required VoidCallback onRetry,
  required Widget Function(T data) builder,
}) {
  final data = section.data;
  if (data != null) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        builder(data),
        if (section.failure != null)
          SectionProblem(
            failure: section.failure!,
            stale: true,
            onRetry: onRetry,
          ),
      ],
    );
  }
  if (section.failure != null) {
    return DetailCard(
      children: [
        SectionProblem(
          failure: section.failure!,
          stale: false,
          onRetry: onRetry,
        ),
      ],
    );
  }
  if (section.loading) {
    return const DetailCard(children: [DetailSkeleton()]);
  }
  return const SizedBox.shrink();
}

/// Переключатель из нескольких вариантов (диапазон, разбивка): ячейки не ниже 48 pt, выбранная названа для чтения с экрана.
class OptionSwitch<T> extends StatelessWidget {
  const OptionSwitch({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelect,
    required this.label,
    required this.keyOf,
    this.fitLabels = false,
  });

  /// Подписи не переносятся и не рвутся посреди слова, а уменьшаются по ширине ячейки («Оптимистичный» в трети строки).
  final bool fitLabels;

  final List<(T, String)> options;
  final T selected;
  final ValueChanged<T> onSelect;
  final String label;
  final String Function(T) keyOf;

  Widget _cellText(Widget text) =>
      fitLabels ? FittedBox(fit: BoxFit.scaleDown, child: text) : text;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: context.masked(label),
      child: Container(
        decoration: BoxDecoration(
          color: p.card,
          border: Border.all(color: p.cardBorder),
          borderRadius: BorderRadius.circular(cardRadius),
        ),
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            for (final (value, text) in options)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: value == selected,
                  label: context.masked(text),
                  excludeSemantics: true,
                  onTap: () => onSelect(value),
                  child: InkWell(
                    key: Key('option-${keyOf(value)}'),
                    borderRadius: BorderRadius.circular(cardRadius - 4),
                    onTap: () => onSelect(value),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: value == selected ? p.accentFill : null,
                        borderRadius: BorderRadius.circular(cardRadius - 4),
                      ),
                      child: CappedScale(
                        child: _cellText(
                          Text(
                            text,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: value == selected ? p.onAccent : p.text,
                              fontWeight: value == selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Кольцо долей: сегменты по `share_bps` в порядке строк, цвета по рангу, «Остальное» цветом [ChartPalette.otherCategory]. Рисунок для
/// чтения с экрана не нужен: смысл несут список под ним и подпись `speech_text`.
class ExpensesDonut extends StatelessWidget {
  const ExpensesDonut({
    super.key,
    required this.categories,
    required this.other,
    required this.size,
    required this.center,
  });

  final List<ExpenseCategoryRow> categories;
  final ExpenseOther? other;
  final double size;
  final Widget center;

  @override
  Widget build(BuildContext context) {
    final colors = <Color>[
      for (final c in categories) categoryColor(context, c.colorRank),
      if (other != null) context.chartColors.otherCategory,
    ];
    final shares = <int>[
      for (final c in categories) c.shareBps,
      if (other != null) other!.shareBps,
    ];
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          ExcludeSemantics(
            child: CustomPaint(
              size: Size.square(size),
              painter: DonutPainter(
                shares: shares,
                colors: colors,
                track: context.chartColors.grid,
                gap: context.chartColors.segmentGap,
                background: context.palette.card,
              ),
            ),
          ),
          Padding(padding: EdgeInsets.all(size * 0.2), child: center),
        ],
      ),
    );
  }
}

/// Рисует кольцо: сегмент на долю, между сегментами зазор цветом карточки. Доли не меньше нуля; пустое кольцо рисует только дорожку.
class DonutPainter extends CustomPainter {
  DonutPainter({
    required this.shares,
    required this.colors,
    required this.track,
    required this.gap,
    required this.background,
  });

  final List<int> shares;
  final List<Color> colors;
  final Color track;
  final double gap;
  final Color background;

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
    final total = shares.fold<int>(0, (a, b) => a + math.max(b, 0));
    if (total <= 0) return;
    var start = -math.pi / 2;
    for (var i = 0; i < shares.length; i++) {
      final share = math.max(shares[i], 0);
      if (share == 0) continue;
      final sweep = 2 * math.pi * share / total;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = colors[i];
      canvas.drawArc(rect, start, sweep, false, paint);
      start += sweep;
    }
    if (gap > 0 && shares.where((s) => s > 0).length > 1) {
      var edge = -math.pi / 2;
      final cut = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke + 2
        ..color = background;
      for (final s in shares) {
        final share = math.max(s, 0);
        if (share == 0) continue;
        canvas.drawArc(
          rect,
          edge - gap / size.width,
          gap * 2 / size.width,
          false,
          cut,
        );
        edge += 2 * math.pi * share / total;
      }
    }
  }

  @override
  bool shouldRepaint(DonutPainter old) =>
      old.shares != shares ||
      old.colors != colors ||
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
  return const DetailBack(
    label: 'Ещё',
    semanticLabel: 'Назад к разделу «Ещё»',
    fallbackPath: morePath,
  );
}

/// «Назад» из статьи и «Требует проверки» к экрану «Расходы» по корню [base].
DetailBack expensesChildBack(String base) => DetailBack(
  label: 'Расходы',
  semanticLabel: 'Назад к расходам',
  fallbackPath: base,
);
