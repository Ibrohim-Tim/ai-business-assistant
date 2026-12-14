import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart' hide Text;

import '../../../app/masked_text.dart';

import '../../../app/brand/brand_gradient.dart';
import '../../../app/brand/brand_motion.dart';
import '../../../app/brand/collapse_form.dart';
import '../../../app/brand/glow_backdrop.dart';
import '../../../app/brand/hero_stage.dart';
import '../../../app/brand/niysa_letters.dart';
import '../../../app/brand/niysa_logo.dart';
import '../../../app/capped_scale.dart';
import '../../../app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import '../../../app/skeleton_hero.dart';
import '../../../app/theme.dart';
import '../../../core/format/calendar_date.dart';
import '../../../core/state/section.dart';
import '../data/highlights_models.dart';
import 'count_up.dart';
import 'overview_messages.dart';

// Карточка компании наверху «Обзора»: название, данные на дату, надпись Niysa и плитки 2 × 2. Фон — фирменный градиент входа (в любой
// теме одинаковый), плитки — белое стекло. Строки плиток сервер присылает готовыми, карточка их не пересчитывает и не форматирует.
// Карточка всегда на месте: пока плитки грузятся, на их месте заглушка, если плиток нет или секция упала — только шапка (текста об
// ошибке нет), высота меняется плавно.

/// Радиус плитки, отступы, высоты (радиус карточки [heroCardRadius] в `hero_stage.dart`).
const double heroCardPadding = 16;
const double heroTileRadius = 16;
const double heroTileMinHeight = 72;
const double heroTileGap = 10;
const double heroTileRowGap = 8;
const double heroTileStripe = 3;
const double heroLogoWidth = 60;

/// Непрозрачность белого: подпись плитки и строка с датой (заливка плитки — `BrandColors.heroTileFill`).
const double heroCaptionAlpha = 0.88;
const double heroDateAlpha = 1.0;

/// Цели плиток по умолчанию, у которых есть куда вести.
const Set<HighlightTarget> heroDefaultOpenable = {
  HighlightTarget.balance,
  HighlightTarget.receivables,
  HighlightTarget.payables,
  HighlightTarget.deadlines,
  HighlightTarget.expenses,
  HighlightTarget.profit,
  HighlightTarget.payments,
};

/// Подпись «требует внимания» в семантике плитки с тоном `attention` и `alert` (полоска не единственный признак).
const String heroNeedsAttention = 'требует внимания';

/// Название карточки для чтения с экрана без названия компании.
const String heroCardLabel = 'Карточка компании';

/// Заглушка плиток: два ряда по две.
const int heroSkeletonRows = 2;

/// До какого масштаба шрифта название клиента может занять две строки.
const double heroTitleTwoLinesUpTo = 1.3;

/// Карточка. [companyName] — название компании (`ClientProfile.name`); `null` — шапка без названия. [onOpen] отдаёт нажатие по
/// плитке: `null` у плитки без перехода (payables, незнакомый target): она не выглядит нажимаемой. [stage] — сцена схлопывания
/// приветствия: ключи для положения и сигнал проявления содержимого.
class OverviewHeroCard extends StatelessWidget {
  const OverviewHeroCard({
    super.key,
    required this.section,
    this.companyName,
    this.onOpen,
    this.stage,
    this.openable = heroDefaultOpenable,
  });

  final Section<Highlights> section;
  final String? companyName;
  final void Function(HighlightTarget target)? onOpen;
  final HeroStage? stage;

  /// Цели, у которых плитка нажимаема; остальные (в том числе незнакомая) без нажатия и
  /// не выглядят нажимаемыми.
  final Set<HighlightTarget> openable;

  @override
  Widget build(BuildContext context) {
    final highlights = section.data;
    final tiles = highlights?.visibleTiles ?? const <HighlightTile>[];
    final loading = section.data == null && section.loading;
    final date = tiles.isEmpty ? null : highlights?.asOf;
    final reveal = stage?.reveal;
    final inner = Padding(
      padding: const EdgeInsets.all(heroCardPadding),
      child: reveal == null
          ? _content(context, tiles, loading, date, null)
          : ValueListenableBuilder<double?>(
              valueListenable: reveal,
              builder: (context, value, _) =>
                  _content(context, tiles, loading, date, value),
            ),
    );
    final bloom = stage?.bloom;
    // Одна и та же цепочка виджетов (`DecoratedBox` → `CustomPaint` → содержимое) в любом состоянии: от скрытого до расцвета и обычного
    // вида. Смена типа родителя пересоздавала бы всё содержимое (счётчики, проявление плиток) посреди набора цифр (8Л).
    final Widget body = bloom == null || reveal == null
        ? _background(inner, hidden: false, paint: null)
        : ListenableBuilder(
            listenable: Listenable.merge([reveal, bloom]),
            child: inner,
            builder: (context, child) {
              // До расцвета фона карточки нет совсем (под приветствием «Обзор» не виден); во время расцвета фон рисует она сама по
              // данным слоя приветствия, потом обычный градиент.
              final seconds = reveal.value;
              return _background(
                child!,
                hidden: seconds != null && seconds < 0,
                paint: bloom.value,
              );
            },
          );
    return KeyedSubtree(key: stage?.cardKey, child: body);
  }

  /// Фон карточки вокруг [child]: [hidden] — фона нет (приветствие ещё закрывает «Обзор»), [paint] — форма расцвета, иначе обычный
  /// градиент со свечениями. Типы виджетов в цепочке всегда одни и те же.
  Widget _background(
    Widget child, {
    required bool hidden,
    required BloomPaint? paint,
  }) {
    final plain = !hidden && paint == null;
    return DecoratedBox(
      decoration: plain
          ? BoxDecoration(
              gradient: brandGradient,
              borderRadius: BorderRadius.circular(heroCardRadius),
            )
          : const BoxDecoration(),
      child: CustomPaint(
        painter: hidden
            ? null
            : paint == null
            ? const _CardGlows(heroCardRadius)
            : _BloomBackground(paint, stage!.cardKey),
        child: child,
      ),
    );
  }

  Widget _content(
    BuildContext context,
    List<HighlightTile> tiles,
    bool loading,
    CalendarDate? date,
    double? reveal,
  ) {
    final title = _Reveal.at(reveal, Duration.zero, contentTitleReveal);
    final dateReveal = _Reveal.at(reveal, Duration.zero, contentTitleReveal);
    final dateText = date == null ? null : freshnessText(formatLongDate(date));
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          container: true,
          header: true,
          excludeSemantics: true,
          label: context.masked(_headerLabel(companyName, dateText)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: CappedScale(
                      // название выезжает из-под маски: обрезка по строке, текст поднимается снизу
                      child: ClipRect(
                        child: Transform.translate(
                          offset: Offset(
                            0,
                            heroTitleSize * 1.4 * (1 - title.alpha),
                          ),
                          child: Text(
                            companyName ?? '',
                            key: stage?.titleKey ?? const Key('hero-title'),
                            // на обычном шрифте название клиента переносится на вторую строку, а не режется многоточием; на крупном
                            // шрифте остаётся одна строка (карточка не растёт вниз)
                            maxLines:
                                MediaQuery.textScalerOf(context).scale(1) <=
                                    heroTitleTwoLinesUpTo
                                ? 2
                                : 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: heroTitleSize,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                              color: BrandColors.white.withValues(
                                alpha: title.alpha,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  KeyedSubtree(
                    key: stage?.logoKey,
                    child: reveal == null
                        ? const NiysaWordmark(width: heroLogoWidth)
                        : _IntroLogo(reveal: reveal, landing: stage!.landing),
                  ),
                ],
              ),
              // строка с датой появляется вместе с плитками: её высота меняется плавно, а не прыжком
              _Smooth(
                child: dateText == null
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: CappedScale(
                          child: Text(
                            dateText,
                            key: const Key('hero-date'),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: BrandColors.white.withValues(
                                alpha: heroDateAlpha * dateReveal.alpha,
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
        _AnimatedTiles(
          tiles: tiles,
          loading: loading,
          reveal: reveal,
          onOpen: onOpen,
          openable: openable,
        ),
      ],
    );
    return column;
  }

  static String _headerLabel(String? name, String? dateText) {
    final parts = [
      if (name != null && name.isNotEmpty) name,
      if (dateText != null) dateText.replaceFirst('Данные', 'данные'),
    ];
    return parts.isEmpty ? heroCardLabel : parts.join(', ');
  }
}

/// Свечения поверх градиента карточки «Обзора» (без приветствия): та же композиция, что на экране приветствия, в долях самой
/// карточки; обрезка по скруглению. Градиент и скругление рисует `DecoratedBox` вокруг.
class _CardGlows extends CustomPainter {
  const _CardGlows(this.radius);

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)));
    paintGlows(canvas, rect);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CardGlows old) => old.radius != radius;
}

/// Форма схлопывания, пока идёт пружина: прямоугольник [BloomPaint.rect] в координатах экрана (карточка сдвигает холст к своему углу);
/// рисует её общая `paintCollapseForm` (ореол, форма, кромка), так что слой приветствия и карточка рисуют её одинаково.
class _BloomBackground extends CustomPainter {
  _BloomBackground(this.frame, this.cardKey);

  final BloomPaint frame;
  final GlobalKey cardKey;

  @override
  void paint(Canvas canvas, Size size) {
    final box = cardKey.currentContext?.findRenderObject();
    final origin = box is RenderBox && box.attached
        ? box.localToGlobal(Offset.zero)
        : Offset.zero;
    paintCollapseForm(
      canvas,
      frame.rect.shift(-origin),
      frame.radius,
      gain: frame.glowGain,
      edge: frame.edge,
    );
  }

  @override
  bool shouldRepaint(_BloomBackground old) => old.frame != frame;
}

/// Логотип карточки при приветствии: буквы по очереди, плашка над «ı» без капли: масштаб по X от 0 до 1 пружиной (`contentBarCurve`).
class _IntroLogo extends StatelessWidget {
  const _IntroLogo({required this.reveal, required this.landing});

  final double reveal;
  final ValueListenable<double?> landing;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double?>(
    valueListenable: landing,
    builder: (context, bar, _) {
      final alpha = <double>[
        for (var i = 0; i < 5; i++)
          _Reveal.at(
            reveal,
            contentLogoLetterStep * i,
            contentLogoLetterDuration,
          ).alpha,
      ];
      return NiysaLetters(
        width: heroLogoWidth,
        letterAlpha: alpha,
        letterRise: [for (final a in alpha) contentLogoRise * (1 - a)],
        barScale: bar == null
            ? 0
            : contentBarCurve.transform(
                (bar / (contentBarDuration.inMicroseconds / 1e6)).clamp(
                  0.0,
                  1.0,
                ),
              ),
        barScaleXOnly: true,
      );
    },
  );
}

/// Проявление элемента по секундам от начала расцвета: [delay] после старта содержимого ([contentStart]), [duration].
class _Reveal {
  const _Reveal(this.alpha, this.rise);

  final double alpha;
  final double rise;

  /// [seconds] — секунды от начала расцвета (`null` — как обычно, всё видно; меньше нуля — скрыто).
  static _Reveal at(double? seconds, Duration delay, Duration duration) {
    if (seconds == null) return const _Reveal(1, 0);
    final start = (contentStart.inMicroseconds + delay.inMicroseconds) / 1e6;
    final q = ((seconds - start) / (duration.inMicroseconds / 1e6)).clamp(
      0.0,
      1.0,
    );
    final eased = Curves.easeOutCubic.transform(q);
    return _Reveal(eased, 0);
  }

  /// Доля 0…1 без смягчения (для счётчика и полосок).
  static double raw(double? seconds, Duration delay, Duration duration) {
    if (seconds == null) return 1;
    final start = (contentStart.inMicroseconds + delay.inMicroseconds) / 1e6;
    return ((seconds - start) / (duration.inMicroseconds / 1e6)).clamp(
      0.0,
      1.0,
    );
  }
}

/// Плавное изменение высоты за [heroCardResize]; без движения (и без анимаций тестов) сразу.
class _Smooth extends StatelessWidget {
  const _Smooth({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animate =
        moneyLoaderAnimationsEnabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (!animate) return child;
    return AnimatedSize(
      duration: heroCardResize,
      alignment: Alignment.topCenter,
      child: child,
    );
  }
}

class _AnimatedTiles extends StatelessWidget {
  const _AnimatedTiles({
    required this.tiles,
    required this.loading,
    required this.reveal,
    required this.onOpen,
    required this.openable,
  });

  final List<HighlightTile> tiles;
  final bool loading;
  final double? reveal;
  final void Function(HighlightTarget target)? onOpen;
  final Set<HighlightTarget> openable;

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (tiles.isNotEmpty) {
      body = _TilesGrid(
        tiles: tiles,
        reveal: reveal,
        onOpen: onOpen,
        openable: openable,
      );
    } else if (loading) {
      const skeleton = HeroTilesSkeleton(
        key: Key('hero-skeleton'),
        rows: heroSkeletonRows,
        tileHeight: heroTileMinHeight,
        gap: heroTileGap,
        rowGap: heroTileRowGap,
        radius: heroTileRadius,
      );
      // Во время приветствия заглушка проявляется вместе с остальным содержимым карточки, а не возникает разом.
      body = reveal == null
          ? skeleton
          : Opacity(
              opacity: _Reveal.at(
                reveal,
                Duration.zero,
                contentTitleReveal,
              ).alpha,
              child: skeleton,
            );
    } else {
      body = const SizedBox(width: double.infinity);
    }
    final content = Padding(
      padding: tiles.isEmpty && !loading
          ? EdgeInsets.zero
          : const EdgeInsets.only(top: 10),
      child: body,
    );
    return _Smooth(child: content);
  }
}

class _TilesGrid extends StatelessWidget {
  const _TilesGrid({
    required this.tiles,
    required this.reveal,
    required this.onOpen,
    required this.openable,
  });

  final List<HighlightTile> tiles;
  final double? reveal;
  final void Function(HighlightTarget target)? onOpen;
  final Set<HighlightTarget> openable;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < tiles.length; i += 2) {
      final pair = tiles.skip(i).take(2).toList();
      rows.add(
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : heroTileRowGap),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = 0; j < pair.length; j++) ...[
                  if (j > 0) const SizedBox(width: heroTileGap),
                  Expanded(
                    child: _TileView(
                      key: Key('hero-tile-${pair[j].id}'),
                      tile: pair[j],
                      index: i + j,
                      reveal: reveal,
                      onOpen: onOpen,
                      openable: openable,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }
    return Column(children: rows);
  }
}

class _TileView extends StatelessWidget {
  const _TileView({
    super.key,
    required this.tile,
    required this.index,
    required this.reveal,
    required this.onOpen,
    required this.openable,
  });

  final HighlightTile tile;
  final int index;
  final double? reveal;
  final void Function(HighlightTarget target)? onOpen;
  final Set<HighlightTarget> openable;

  bool get _tappable => onOpen != null && openable.contains(tile.target);

  @override
  Widget build(BuildContext context) {
    final animate =
        moneyLoaderAnimationsEnabled &&
        !MediaQuery.disableAnimationsOf(context);
    // Плитка проявляется и сдвигается на [contentTileRise] за [contentTileDuration] (старт [contentTileDelay] + шаг [contentTileStep] × i);
    // цифры набираются от нуля до строки сервера [contentCountUp], полоска тревоги рисуется сверху вниз. Без приветствия
    // (`reveal == null`) всё сразу на месте.
    final delay = contentTileDelay + contentTileStep * index;
    final appear = _Reveal.raw(reveal, delay, contentTileDuration);
    final counter = _Reveal.raw(reveal, delay, contentCountUp);
    final stripe = _Reveal.raw(reveal, delay, contentStripeDraw);
    // Тайл, пришедший позже схлопывания (или без приветствия): собственное проявление.
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: reveal == null && animate ? 0 : 1, end: 1),
      duration: animate ? heroTileFade : Duration.zero,
      builder: (context, fade, _) {
        final alpha = (reveal == null ? 1.0 : appear) * fade;
        return Transform.translate(
          offset: Offset(
            0,
            reveal == null ? 0 : contentTileRise * (1 - appear),
          ),
          child: _tileBody(context, alpha, counter, stripe),
        );
      },
    );
  }

  Widget _tileBody(
    BuildContext context,
    double alpha,
    double counter,
    double stripeDraw,
  ) {
    final stripe = switch (tile.tone) {
      HighlightTone.attention => BrandColors.yellow,
      HighlightTone.alert => BrandColors.heroAlertStripe,
      HighlightTone.neutral => null,
    };
    final trend = tile.trend;
    final label = [
      tile.value,
      tile.caption,
      if (trend != null) trend.text,
      if (tile.needsAttention) heroNeedsAttention,
    ].join(', ');
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          CappedScale(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: _CountText(
                textKey: Key('hero-value-${tile.id}'),
                value: context.masked(tile.value),
                progress: counter,
                animate:
                    moneyLoaderAnimationsEnabled &&
                    !MediaQuery.disableAnimationsOf(context),
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: BrandColors.white.withValues(alpha: alpha),
                ),
              ),
            ),
          ),
          const SizedBox(height: 3),
          CappedScale(
            child: Text(
              tile.caption,
              key: Key('hero-caption-${tile.id}'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                height: 1.25,
                color: BrandColors.white.withValues(
                  alpha: heroCaptionAlpha * alpha,
                ),
              ),
            ),
          ),
          if (trend != null) ...[
            const SizedBox(height: 2),
            CappedScale(
              child: _TrendLine(trend: trend, alpha: alpha, tileId: tile.id),
            ),
          ],
        ],
      ),
    );
    final body = Stack(
      children: [
        content,
        if (stripe != null)
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: heroTileStripe,
            child: FractionallySizedBox(
              alignment: Alignment.topCenter,
              heightFactor: stripeDraw,
              child: ColoredBox(
                key: Key('hero-stripe-${tile.id}'),
                color: stripe.withValues(alpha: alpha),
              ),
            ),
          ),
      ],
    );
    final material = Material(
      color: BrandColors.heroTileFill.withValues(
        alpha: BrandColors.heroTileFill.a * alpha,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(heroTileRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: _tappable
          ? InkWell(onTap: () => onOpen!(tile.target), child: body)
          : body,
    );
    return Semantics(
      container: true,
      button: _tappable,
      label: context.masked(label),
      excludeSemantics: true,
      onTap: _tappable ? () => onOpen!(tile.target) : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: heroTileMinHeight),
        child: material,
      ),
    );
  }
}

/// Число плитки: набор цифр до строки сервера на доле [progress] (от расцвета), а когда набор закончен и пришло другое значение
/// (повторный запрос), плавный переход от показанного к новому за [heroValueSwap]. Значение не изменилось: ничего не стартует и
/// не прерывается. Ключ [textKey] стоит на самом `Text` (по нему тесты читают строку).
class _CountText extends StatefulWidget {
  const _CountText({
    required this.textKey,
    required this.value,
    required this.progress,
    required this.animate,
    required this.style,
  });

  final Key textKey;
  final String value;
  final double progress;
  final bool animate;
  final TextStyle style;

  @override
  State<_CountText> createState() => _CountTextState();
}

class _CountTextState extends State<_CountText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _swap = AnimationController(
    vsync: this,
    duration: heroValueSwap,
  );
  String? _from;

  @override
  void didUpdateWidget(_CountText old) {
    super.didUpdateWidget(old);
    if (old.value == widget.value) return;
    // пока цифры ещё набираются, они сами идут к новому значению; переход нужен только поверх уже показанного итога
    if (widget.animate && old.progress >= 1 && widget.progress >= 1) {
      _from = _swap.isAnimating ? _shownNow(old.value) : old.value;
      _swap.forward(from: 0);
    } else {
      _swap.stop();
      _from = null;
    }
  }

  String _shownNow(String fallback) {
    final from = _from;
    return from == null
        ? fallback
        : CountUpTemplate.between(from, fallback, _swap.value);
  }

  @override
  void dispose() {
    _swap.dispose();
    super.dispose();
  }

  // Одна и та же цепочка виджетов с переходом и без него: иначе `Text` пересоздавался бы при смене значения.
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _swap,
    builder: (context, _) {
      final from = _from;
      return _text(
        from == null || !_swap.isAnimating
            ? countUpText(widget.value, widget.progress)
            : CountUpTemplate.between(from, widget.value, _swap.value),
      );
    },
  );

  Widget _text(String data) => Text(
    data,
    key: widget.textKey,
    maxLines: 1,
    softWrap: false,
    style: widget.style,
  );
}

class _TrendLine extends StatelessWidget {
  const _TrendLine({
    required this.trend,
    required this.alpha,
    required this.tileId,
  });

  final String tileId;
  final HighlightTrend trend;
  final double alpha;

  @override
  Widget build(BuildContext context) {
    final (color, icon) = switch (trend.direction) {
      HighlightDirection.up => (BrandColors.heroTrendUp, Icons.arrow_upward),
      HighlightDirection.down => (
        BrandColors.heroTrendDown,
        Icons.arrow_downward,
      ),
      HighlightDirection.flat => (
        BrandColors.white.withValues(alpha: heroCaptionAlpha),
        Icons.remove,
      ),
    };
    final shown = color.withValues(alpha: color.a * alpha);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 12, color: shown),
        ),
        const SizedBox(width: 2),
        Expanded(
          child: Text(
            trend.text,
            key: Key('hero-trend-$tileId'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              height: 1.25,
              fontWeight: FontWeight.w700,
              color: shown,
            ),
          ),
        ),
      ],
    );
  }
}
