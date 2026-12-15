import 'package:flutter/material.dart' hide Text;
import 'package:go_router/go_router.dart';

import '../../features/charts/ui/chart_colors.dart';
import '../../features/charts/ui/charts_messages.dart';
import '../../features/overview/ui/overview_messages.dart' show overviewTitle;
import '../capped_scale.dart';
import '../detail_top_bar.dart';
import '../masked_text.dart';
import '../pull_to_refresh.dart';
import '../router.dart'
    show
        DetailOrigin,
        chartsPathRoot,
        chartsReceivablesPath,
        homePathRoot,
        homeReceivablesPath,
        morePath;
import '../scroll_to_top_button.dart';
import '../theme.dart';

// Каркас внутренних экранов: «назад» к экрану-источнику, страница с закреплённой панелью, карточка и строка значений. Общий для всех
// фич (до аудита 2026-12-15 лежал в charts/ui/chart_details.dart, откуда его брали 17 файлов других фич).

/// Откуда открыты подробности: роутер кладёт его над страницей по префиксу пути (`/home/…` — «Обзор», `/charts/…` — «Графики»).
/// Без роутера (виджет-тесты экрана) подразумеваются «Графики».
class DetailOriginScope extends InheritedWidget {
  const DetailOriginScope({
    super.key,
    required this.origin,
    required super.child,
  });

  final DetailOrigin origin;

  static DetailOrigin of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DetailOriginScope>()?.origin ??
      DetailOrigin.charts;

  @override
  bool updateShouldNotify(DetailOriginScope old) => origin != old.origin;
}

/// Кнопка «назад» на экране подробностей: видимая подпись, подпись для чтения с экрана и куда вести, если под экраном нет другой
/// страницы. По умолчанию (`null`) берётся по происхождению: «Обзор» или «Графики». Список должников указывает «Кто должен».
class DetailBack {
  const DetailBack({
    required this.label,
    required this.semanticLabel,
    required this.fallbackPath,
  });

  final String label;
  final String semanticLabel;
  final String fallbackPath;

  /// «‹ Кто должен» с запасным переходом на дебиторку того же происхождения.
  factory DetailBack.receivables(DetailOrigin origin) => DetailBack(
    label: receivablesCardTitle,
    semanticLabel: backToReceivablesLabel,
    fallbackPath: origin == DetailOrigin.overview
        ? homeReceivablesPath
        : chartsReceivablesPath,
  );

  factory DetailBack.origin(DetailOrigin origin) =>
      origin == DetailOrigin.overview
      ? const DetailBack(
          label: overviewTitle,
          semanticLabel: backToOverviewLabel,
          fallbackPath: homePathRoot,
        )
      : const DetailBack(
          label: chartsTitle,
          semanticLabel: backToChartsLabel,
          fallbackPath: chartsPathRoot,
        );
}

/// «‹ Ещё»: экран открыт из раздела «Ещё».
const DetailBack moreBack = DetailBack(
  label: 'Ещё',
  semanticLabel: 'Назад к разделу «Ещё»',
  fallbackPath: morePath,
);

/// Кнопка «назад» с учётом того, откуда экран открыт: точка входа, которая ведёт на экран из другого места (например, «Контроль учёта»
/// с «Обзора» или «Расходы» из «Движения денег»), кладёт свою [DetailBack] в `extra` перехода; без неё берётся [fallback] экрана.
DetailBack detailBackFor(BuildContext context, DetailBack fallback) {
  try {
    final extra = GoRouterState.of(context).extra;
    return extra is DetailBack ? extra : fallback;
  } on GoError {
    // каркас без роутера (виджет-тест компонента): подсказки нет, берётся кнопка экрана
    return fallback;
  }
}

/// Назад из подробностей: на экран, откуда они открыты. Если под экраном нет другой страницы (переход по ссылке), переход на
/// [fallback] (по умолчанию «Обзор» или вкладка «Графики» по происхождению).
void closeChartDetail(BuildContext context, {String? fallback}) {
  if (context.canPop()) {
    context.pop();
  } else {
    context.go(
      fallback ??
          (DetailOriginScope.of(context) == DetailOrigin.overview
              ? homePathRoot
              : chartsPathRoot),
    );
  }
}

/// Каркас детали: закреплённая панель с «назад» (`DetailTopBar`, слева «‹ предыдущий экран», по центру маленький заголовок после
/// прокрутки), под ней большой заголовок, подзаголовок и содержимое в списке; тянуть вниз — обновить [onRefresh]. Панели вкладок на детали
/// нет (её прячет оболочка). [longList] добавляет кнопку «вверх» (`ScrollToTopButton`) для длинных списков.
class ChartDetailPage extends StatefulWidget {
  const ChartDetailPage({
    super.key,
    required this.title,
    required this.children,
    required this.onRefresh,
    this.subtitle,
    this.back,
    this.longList = false,
  });

  final String title;
  final String? subtitle;

  /// Кнопка «назад»; `null` — по происхождению подробностей.
  final DetailBack? back;
  final List<Widget> children;
  final Future<void> Function() onRefresh;

  /// Длинный список: рисуется кнопка «вверх».
  final bool longList;

  @override
  State<ChartDetailPage> createState() => _ChartDetailPageState();
}

class _ChartDetailPageState extends State<ChartDetailPage> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final target = detailBackFor(
      context,
      widget.back ?? DetailBack.origin(DetailOriginScope.of(context)),
    );
    return Scaffold(
      // низ не обрезается безопасной областью: список идёт до нижнего края экрана, а внизу отступ на индикатор «домой» (см. паддинг
      // списка), поэтому последний элемент прокручивается выше индикатора и нигде не режется границей
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            DetailTopBar(
              backLabel: target.label,
              backSemanticLabel: target.semanticLabel,
              onBack: () =>
                  closeChartDetail(context, fallback: target.fallbackPath),
              title: widget.title,
              controller: _controller,
            ),
            Expanded(
              child: Stack(
                children: [
                  PullToRefresh(
                    onRefresh: widget.onRefresh,
                    child: ListView(
                      controller: _controller,
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(
                        screenPadding,
                        4,
                        screenPadding,
                        24 + MediaQuery.paddingOf(context).bottom,
                      ),
                      children: [
                        CappedScale(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Semantics(
                                container: true,
                                header: true,
                                child: Text(
                                  widget.title,
                                  key: const Key('detail-title'),
                                  style: theme.textTheme.headlineLarge,
                                ),
                              ),
                              if (widget.subtitle != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  widget.subtitle!,
                                  key: const Key('detail-subtitle'),
                                  style: theme.subtitle,
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: cardGap),
                        ...widget.children,
                      ],
                    ),
                  ),
                  if (widget.longList)
                    ScrollToTopButton(controller: _controller),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Карточка детали: белая, с рамкой; [title] — необязательный заголовок раздела.
class DetailCard extends StatelessWidget {
  const DetailCard({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: cardDecoration(context),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) ...[
          Semantics(
            container: true,
            header: true,
            child: Text(
              title!,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 8),
        ],
        ...children,
      ],
    ),
  );
}

/// Строка таблицы значений: подпись слева, сумма справа (на крупном шрифте под подписью); читается с экрана одной записью.
/// Суммы не переносятся, а уменьшаются по ширине; подписи переносятся по словам.
class DetailValueRow extends StatelessWidget {
  const DetailValueRow({
    super.key,
    required this.label,
    required this.value,
    this.notes = const [],
    this.color,
    this.bar,
    this.semanticLabel,
    this.onOpen,
  });

  final String label;
  final String value;

  /// Подпись для чтения с экрана вместо склейки текстов строки (например, полное имя, когда на экране оно обрезано).
  final String? semanticLabel;

  /// Строка ведёт дальше (список должников корзины): справа шеврон «›», нажимается вся строка (не ниже 48), для чтения с экрана
  /// кнопка с подсказкой «Открыть список».
  final VoidCallback? onOpen;

  /// Дополнительные строки значений под основной (прошлый период, изменение, примечание).
  final List<String> notes;

  /// Цветной квадрат слева (соответствие полосе).
  final Color? color;

  /// Доля 0…1 для тонкой полосы под строкой (только для глаза, из семантики исключена).
  final double? bar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 2,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (color != null) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(
                            color: context.chartColors.outline,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  // Название всегда переносится целиком: ничего не обрезается и не заменяется многоточием (правило проекта).
                  Flexible(
                    child: Text(label, style: theme.textTheme.titleSmall),
                  ),
                ],
              ),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    value,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (bar != null) ...[
          const SizedBox(height: 6),
          ExcludeSemantics(
            child: _ShareBar(share: bar!, color: color),
          ),
        ],
        for (final note in notes)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(note, style: theme.subtitle),
          ),
      ],
    );
    final open = onOpen;
    final Widget body = open == null
        ? Padding(padding: const EdgeInsets.only(top: 10), child: content)
        : Padding(
            padding: const EdgeInsets.only(top: 4),
            child: InkWell(
              onTap: open,
              borderRadius: BorderRadius.circular(8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: content),
                    const SizedBox(width: 8),
                    ExcludeSemantics(
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 24,
                        color: context.palette.accent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
    final spoken = semanticLabel;
    if (spoken != null) {
      return Semantics(
        container: true,
        button: open != null,
        hint: open == null ? null : openListHint,
        onTap: open,
        label: context.masked(spoken),
        excludeSemantics: true,
        child: body,
      );
    }
    return MergeSemantics(
      child: open == null
          ? body
          : Semantics(
              button: true,
              hint: openListHint,
              onTap: open,
              child: body,
            ),
    );
  }
}

/// Тонкая полоса доли: фон светлый, заливка цветом статьи.
class _ShareBar extends StatelessWidget {
  const _ShareBar({required this.share, this.color});

  final double share;
  final Color? color;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(4),
    child: SizedBox(
      height: 8,
      child: Stack(
        children: [
          Container(color: context.chartColors.grid),
          FractionallySizedBox(
            widthFactor: share.clamp(0.0, 1.0),
            child: Container(color: color ?? context.chartColors.line),
          ),
        ],
      ),
    ),
  );
}
