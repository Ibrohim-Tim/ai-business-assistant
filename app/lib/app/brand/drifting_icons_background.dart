import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../money_loader.dart' show moneyLoaderAnimationsEnabled;
import '../theme.dart';
import 'brand_glyphs.dart';
import 'brand_gradient.dart';
import 'brand_motion.dart';
import 'drifting_icons_layout.dart';

/// Тихий фон из знаков: лента плывёт сверху вниз чуть по диагонали ([ribbonAngleDeg] от вертикали), знаки идут в фиксированном
/// порядке, рассыпаны по всей ширине без рядов, лента зациклена без шва. Фон сам ничего не закрашивает (бирюзовый даёт экран) и
/// ничего не знает о том, где стоит: занимает всё место, которое ему дали (`Positioned.fill` в `Stack`), не принимает нажатий и не
/// читается с экрана.
///
/// Кадр почти бесплатный. Плитка знаков (все 17 знаков одной длины ленты) один раз рисуется в растр (`ui.Image`, с учётом
/// `devicePixelRatio`), а анимация только сдвигает готовую плитку вдоль ленты по модулю её длины: на кадр два-четыре
/// `drawImageRect` и один поворот, без контуров, `Path`, `saveLayer`, `ShaderMask` и `Opacity`. Проявление сверху и растворение
/// снизу сделаны двумя неподвижными полосами цвета фона (цвета берутся из градиента [backdrop], того же, что у самого фона), а не
/// прозрачностью знаков. Растр пересоздаётся только при смене размера экрана, `devicePixelRatio` или цвета знаков.
///
/// Размер берётся из `MediaQuery.sizeOf` (размер экрана БЕЗ клавиатуры): раскладка и растр от `viewInsets` не зависят, при показе
/// клавиатуры лента ничего не перестраивает и не перерисовывает, но продолжает плыть. Фон рассчитан на весь экран.
///
/// Один `AnimationController` в повторе, его период равен длине плитки, делённой на скорость, поэтому конец периода совпадает с
/// началом. Движение уважает «Уменьшить движение» (`MediaQuery.disableAnimations`): лента стоит, контроллер не запускается; так же
/// выключает её [moneyLoaderAnimationsEnabled] (его выключают все тесты, чтобы `pumpAndSettle` не ждал вечной анимации). Пока
/// поверх экрана идёт переход на другой (`ModalRoute.secondaryAnimation` не в покое), лента стоит: под переходом она не нужна, а
/// кадры уходят на сам переход. Значения подкручиваются в `brand_motion.dart`.
class DriftingIconsBackground extends StatefulWidget {
  const DriftingIconsBackground({
    super.key,
    this.color,
    this.backdrop = brandGradient,
  });

  /// Цвет знаков до прозрачности; по умолчанию белый бренда.
  final Color? color;

  /// Градиент фона, на котором лежит лента (по нему красятся полосы затухания у верхнего и нижнего края).
  final LinearGradient backdrop;

  /// Сколько раз растр плитки строился с начала процесса: для тестов («не чаще, чем при смене размера»).
  @visibleForTesting
  static int debugRasterCount = 0;

  @override
  State<DriftingIconsBackground> createState() =>
      _DriftingIconsBackgroundState();
}

/// Растр ограничен масштабом 2: 3× на телефоне вчетверо дороже по памяти (около 14 МБ против 6 МБ на 390 × 844), а у тонких линий
/// с прозрачностью 0,10 разницы глазом нет.
const double _maxRasterScale = 2;

class _RasterKey {
  const _RasterKey(this.size, this.scale, this.color);

  final Size size;
  final double scale;
  final Color color;

  @override
  bool operator ==(Object other) =>
      other is _RasterKey &&
      other.size == size &&
      other.scale == scale &&
      other.color == color;

  @override
  int get hashCode => Object.hash(size, scale, color);
}

class _DriftingIconsBackgroundState extends State<DriftingIconsBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 40),
  );

  ui.Image? _tile;
  _RasterKey? _tileKey;
  RibbonViewport _viewport = const RibbonViewport(0, 0);
  Animation<double>? _covered;
  bool _animate = false;

  bool get _coveredByTransition =>
      _covered != null && _covered!.status != AnimationStatus.dismissed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate =
        moneyLoaderAnimationsEnabled &&
        !MediaQuery.disableAnimationsOf(context);
    final next = ModalRoute.of(context)?.secondaryAnimation;
    if (!identical(next, _covered)) {
      _covered?.removeStatusListener(_onCoveredStatus);
      _covered = next;
      next?.addStatusListener(_onCoveredStatus);
    }
    _syncRunning();
  }

  void _onCoveredStatus(AnimationStatus _) => _syncRunning();

  /// Лента идёт, если анимации включены и экран не закрывает переход.
  void _syncRunning() {
    final run = _animate && !_coveredByTransition;
    if (!run && _controller.isAnimating) {
      _controller.stop();
    } else if (run && !_controller.isAnimating) {
      _controller.repeat();
    }
  }

  /// Период под размер: за него лента сдвигается ровно на длину плитки. Другой размер (поворот экрана) даёт другую длину плитки
  /// и период, повтор перезапускается с текущего места.
  void _syncPeriod() {
    final period = Duration(
      microseconds:
          (ribbonPeriodSeconds(_viewport) * Duration.microsecondsPerSecond)
              .round(),
    );
    if (_controller.duration == period) return;
    _controller.duration = period;
    if (_controller.isAnimating) {
      // вне сборки: `repeat` меняет значение и уведомляет слушателей
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _animate && !_coveredByTransition) {
          _controller.repeat();
        }
      });
    }
  }

  void _ensureTile(Size size, double dpr, Color color) {
    final key = _RasterKey(size, math.min(dpr, _maxRasterScale), color);
    if (key == _tileKey) return;
    _tile?.dispose();
    _tile = renderRibbonTile(_viewport, key.scale, color);
    _tileKey = key;
    DriftingIconsBackground.debugRasterCount++;
  }

  @override
  void dispose() {
    _covered?.removeStatusListener(_onCoveredStatus);
    _controller.dispose();
    _tile?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final color = widget.color ?? BrandColors.white;
    _viewport = RibbonViewport(size.width, size.height);
    _ensureTile(size, dpr, color);
    _syncPeriod();
    final fade = ribbonEdgeFade * size.height;
    return ExcludeSemantics(
      child: IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: CustomPaint(
                painter: DriftingIconsPainter(
                  tile: _tile!,
                  viewport: _viewport,
                  progress: _controller,
                ),
              ),
            ),
            if (fade > 0) ...[
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: fade,
                child: _FadeStrip(
                  backdrop: widget.backdrop,
                  from: 0,
                  to: ribbonEdgeFade,
                  edgeAtStart: true,
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: fade,
                child: _FadeStrip(
                  backdrop: widget.backdrop,
                  from: 1 - ribbonEdgeFade,
                  to: 1,
                  edgeAtStart: false,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Неподвижная полоса цвета фона у края экрана: у самого края непрозрачная (знаки не видны), к середине экрана прозрачная
/// (знаки видны полностью), плавной ступенью той же формы, что у `ribbonOpacityAt`. Цвет в каждой точке — цвет градиента фона на
/// этой высоте, поэтому полоса неотличима от фона.
class _FadeStrip extends StatelessWidget {
  const _FadeStrip({
    required this.backdrop,
    required this.from,
    required this.to,
    required this.edgeAtStart,
  });

  final LinearGradient backdrop;

  /// Доли высоты экрана, которые закрывает полоса.
  final double from;
  final double to;

  /// Край экрана у начала полосы (верх) или у конца (низ).
  final bool edgeAtStart;

  static const int _steps = 8;

  @override
  Widget build(BuildContext context) {
    final colors = <Color>[];
    final stops = <double>[];
    for (var i = 0; i <= _steps; i++) {
      final p = i / _steps; // 0 у начала полосы, 1 у конца
      final distance = edgeAtStart ? p : 1 - p; // 0 у края экрана
      final t =
          distance * distance * (3 - 2 * distance); // как в ribbonOpacityAt
      colors.add(
        brandGradientColorAt(
          backdrop,
          from + (to - from) * p,
        ).withValues(alpha: 1 - t),
      );
      stops.add(p);
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
          stops: stops,
        ),
      ),
    );
  }
}

/// Рисует плитку знаков в растр для экрана [v] с масштабом [scale] (пикселей на pt). Плитка — прямоугольник в системе ленты:
/// шириной с полосу экрана, длиной [ribbonTileLength]; знак, торчащий за нижний или верхний край, нарисован и на противоположном
/// краю, поэтому соседние копии плитки сходятся без шва. Прозрачность знаков [ribbonIconOpacity] запечена в растр. Вызывающий
/// отдаёт готовый растр и освобождает его (`dispose`).
ui.Image renderRibbonTile(RibbonViewport v, double scale, Color color) {
  final tile = ribbonTileLength(v);
  final band = ribbonBand(v);
  final width = math.max(1, (band.extent * scale).ceil());
  final height = math.max(1, (tile * scale).ceil());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(width / band.extent, height / tile);
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = ribbonStrokeUnits
    ..color = color.withValues(alpha: color.a * ribbonIconOpacity);
  final theta = ribbonAngleDeg * math.pi / 180;
  for (final slot in ribbonSlots(v)) {
    final glyph = ribbonGlyphPath(slot.kind);
    for (final copy in const [-1, 0, 1]) {
      final u = slot.u + copy * tile;
      // знак целиком вне плитки (по ленте): его частей в растре нет
      if (u + slot.size / 2 < 0 || u - slot.size / 2 > tile) continue;
      canvas.save();
      canvas.translate(slot.w, u);
      // плитка ляжет на экран повёрнутой на −θ: чтобы знак стоял на экране с поворотом slot.rotation, в плитке он повёрнут на
      // slot.rotation + θ
      canvas.rotate(slot.rotation + theta);
      canvas.scale(slot.size / ribbonGlyphGrid);
      canvas.translate(-ribbonGlyphGrid / 2, -ribbonGlyphGrid / 2);
      canvas.drawPath(glyph, paint);
      canvas.restore();
    }
  }
  final picture = recorder.endRecording();
  final image = picture.toImageSync(width, height);
  picture.dispose();
  return image;
}

/// Кладёт готовую плитку на экран: сдвиг вдоль ленты по модулю её длины, копии подряд, всё внутри одного поворота. Время берётся
/// из [progress] (0…1 за период контроллера); после последнего кадра периода рисунок тот же, что в 0.
class DriftingIconsPainter extends CustomPainter {
  DriftingIconsPainter({
    required this.tile,
    required this.viewport,
    required this.progress,
  }) : _tileLength = ribbonTileLength(viewport),
       _band = ribbonBand(viewport),
       super(repaint: progress);

  final ui.Image tile;
  final RibbonViewport viewport;
  final Animation<double> progress;

  // Всё, что зависит только от размера экрана, считается один раз при создании, а не на кадр.
  final double _tileLength;
  final ({double start, double extent}) _band;
  static final double _theta = ribbonAngleDeg * math.pi / 180;
  static final double _sin = math.sin(_theta), _cos = math.cos(_theta);

  /// Без сглаживания краёв: копии плитки лежат встык, а сглаженные края двух соседних квадов оставили бы тонкий шов.
  final Paint _paint = Paint()
    ..isAntiAlias = false
    ..filterQuality = FilterQuality.low;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final shift = progress.value * _tileLength;
    final coverage = viewport.width * _sin + viewport.height * _cos;
    const reserve = ribbonIconMaxSize;
    final src = Rect.fromLTWH(
      0,
      0,
      tile.width.toDouble(),
      tile.height.toDouble(),
    );
    canvas.clipRect(Offset.zero & size);
    // система ленты: начало полосы по w, поворот на −θ (ось b ляжет вдоль движения вниз и вправо, ось a поперёк)
    canvas.translate(_band.start * _cos, -_band.start * _sin);
    canvas.rotate(-_theta);
    var k = ((-reserve - shift) / _tileLength).floor();
    for (; shift + k * _tileLength < coverage + reserve; k++) {
      final top = shift + k * _tileLength;
      if (top + _tileLength < -reserve) continue;
      canvas.drawImageRect(
        tile,
        src,
        Rect.fromLTWH(0, top, _band.extent, _tileLength),
        _paint,
      );
    }
  }

  @override
  bool shouldRepaint(DriftingIconsPainter old) =>
      old.tile != tile || old.viewport != viewport || old.progress != progress;
}

/// Период ленты на экране [size] (за него контроллер делает один оборот).
Duration driftingIconsPeriod(Size size) => Duration(
  microseconds:
      (ribbonPeriodSeconds(RibbonViewport(size.width, size.height)) *
              Duration.microsecondsPerSecond)
          .round(),
);
