import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;

import 'capped_scale.dart';

/// Подпись индикатора загрузки для чтения с экрана. Рисунок вне семантики, читается только она.
const String moneyLoaderLabel = 'Загрузка';

/// Индикатор загрузки на анимации включён. Выключается одной настройкой (в `test/flutter_test_config.dart` для всех тестов и в
/// `e2eLayer` для сквозных): тогда виджет рисует статичный ₽ без единого тикера, и `pumpAndSettle` не ждёт вечной анимации.
bool moneyLoaderAnimationsEnabled = true;

/// Сколько знаков в наборе: ₽, диаграмма из трёх столбиков, «AI» в квадрате, календарь, щит с галочкой (по порядку индексов 0…4).
const int moneyLoaderGlyphCount = 5;

/// Время одного знака, мс: рисуется штрихом, стоит целиком, стирается в обратную сторону. У всех знаков одинаковое.
const int moneyLoaderDrawMs = 800;
const int moneyLoaderHoldMs = 400;
const int moneyLoaderEraseMs = 800;
const int moneyLoaderGlyphMs =
    moneyLoaderDrawMs + moneyLoaderHoldMs + moneyLoaderEraseMs;

/// Один цикл: все знаки подряд, без пауз между ними (следующий начинает рисоваться там, где стёрся предыдущий). Дальше по кругу.
const Duration moneyLoaderCycle = Duration(
  milliseconds: moneyLoaderGlyphCount * moneyLoaderGlyphMs,
);

/// Кадр индикатора: какой знак (индекс в наборе) и насколько он дорисован штрихом от начала контура (0…1; при стирании
/// прогресс убывает, то есть штрих сматывается к началу с конца).
class MoneyLoaderFrame {
  const MoneyLoaderFrame(this.glyph, this.progress);

  final int glyph;
  final double progress;

  @override
  bool operator ==(Object other) =>
      other is MoneyLoaderFrame &&
      other.glyph == glyph &&
      other.progress == progress;

  @override
  int get hashCode => Object.hash(glyph, progress);

  @override
  String toString() => 'MoneyLoaderFrame($glyph, $progress)';
}

/// Чистая функция «время → кадр». Время берётся по модулю цикла (отрицательное тоже). Каждый знак занимает
/// [moneyLoaderGlyphMs]: первые [moneyLoaderDrawMs] рисуется (прогресс 0 → 1, `easeInOut`), потом [moneyLoaderHoldMs] стоит
/// целиком, последние [moneyLoaderEraseMs] стирается по тому же контуру с конца к началу (прогресс 1 → 0, `easeInOut`). На стыке
/// знаков прогресс предыдущего приходит к 0, и со следующего мгновения тот же момент занимает следующий знак с нуля.
MoneyLoaderFrame moneyLoaderFrameAt(Duration elapsed) {
  // целые микросекунды: остаток от деления всегда в [0, цикл), поэтому индекс знака не выходит за набор
  final t = elapsed.inMicroseconds % moneyLoaderCycle.inMicroseconds;
  const glyphUs = moneyLoaderGlyphMs * 1000;
  final glyph = t ~/ glyphUs;
  final local = (t % glyphUs) / 1000; // миллисекунды внутри времени знака
  if (local < moneyLoaderDrawMs) {
    return MoneyLoaderFrame(
      glyph,
      Curves.easeInOut.transform(local / moneyLoaderDrawMs),
    );
  }
  if (local < moneyLoaderDrawMs + moneyLoaderHoldMs) {
    return MoneyLoaderFrame(glyph, 1);
  }
  final erased =
      (local - moneyLoaderDrawMs - moneyLoaderHoldMs) / moneyLoaderEraseMs;
  return MoneyLoaderFrame(glyph, 1 - Curves.easeInOut.transform(erased));
}

// ---- знаки, нарисованные вручную: контуры в квадрате 24 × 24, без шрифта. Расстояние между осями линий, которые не
// должны сливаться, не меньше суммы половин их толщин и 0,5; сливаются только намеренные стыки (перекладина с ногами «A»,
// кольца с корпусом календаря, галочка со щитом не стыкуется).

/// ₽ (два контура): ножка с чашей буквы Р одним штрихом и нижняя перекладина.
Path _rouble() => Path()
  // ножка и чаша буквы Р
  ..moveTo(8, 20)
  ..lineTo(8, 4)
  ..lineTo(14.5, 4)
  ..cubicTo(19.5, 4, 19.5, 13, 14.5, 13)
  ..lineTo(8, 13)
  // нижняя перекладина
  ..moveTo(5, 16.5)
  ..lineTo(13.5, 16.5);

/// Оси диаграммы (один контур): буква «L», сначала вертикальная ось сверху вниз, затем горизонтальная слева направо; основная
/// линия. По оси линии 15 × 15, видимый размер знака с линией 17,5 × 17,5 по центру.
Path _chartAxes() => Path()
  ..moveTo(4.5, 4.5)
  ..lineTo(4.5, 19.5)
  ..lineTo(19.5, 19.5);

/// Три столбика диаграммы внутри угла осей (три контура, линия [moneyLoaderBarStrokeUnits]): вертикальные отрезки с круглыми
/// концами снизу вверх, слева направо. Видимая высота (с концами) 6,4, 12,8 и 10,4 (первый самый низкий, второй самый высокий,
/// третий чуть ниже второго), ширина 3,2; зазор между столбиками, до вертикальной оси и до горизонтальной 1,4 (между краями
/// линий); общий видимый низ y = 16,85.
Path _bars() => Path()
  ..moveTo(8.75, 15.25)
  ..lineTo(8.75, 12.05)
  ..moveTo(13.35, 15.25)
  ..lineTo(13.35, 5.65)
  ..moveTo(17.95, 15.25)
  ..lineTo(17.95, 8.05);

/// Квадрат со скруглёнными углами вокруг «AI» (один замкнутый контур): по оси линии 15,5 × 15,5, скругление 4,5; видимый размер
/// с линией 18 × 18 по центру.
Path _aiSquare() => Path()
  ..moveTo(8.75, 4.25)
  ..lineTo(15.25, 4.25)
  ..quadraticBezierTo(19.75, 4.25, 19.75, 8.75)
  ..lineTo(19.75, 15.25)
  ..quadraticBezierTo(19.75, 19.75, 15.25, 19.75)
  ..lineTo(8.75, 19.75)
  ..quadraticBezierTo(4.25, 19.75, 4.25, 15.25)
  ..lineTo(4.25, 8.75)
  ..quadraticBezierTo(4.25, 4.25, 8.75, 4.25)
  ..close();

/// Буквы «A» и «I» внутри квадрата (три контура): «A» двумя ногами одним штрихом и перекладиной, «I» одной чертой. Высота по оси
/// 7 (видимая 8,5 при линии 1,5 и 9 при 2,0), пара по центру квадрата, от букв до квадрата не меньше 3,25 между осями.
Path _aiLetters() => Path()
  // «A»: левая нога вверх к вершине и правая вниз
  ..moveTo(7.5, 15.5)
  ..lineTo(10.4, 8.5)
  ..lineTo(13.3, 15.5)
  // перекладина «A» (концы на ногах)
  ..moveTo(8.37, 13.4)
  ..lineTo(12.43, 13.4)
  // «I»: одна вертикальная черта
  ..moveTo(16.5, 8.5)
  ..lineTo(16.5, 15.5);

/// Календарь (три контура): корпус с заголовочной чертой одним штрихом (черта, правая сторона вверх, верх, левая сторона вниз
/// через черту, низ, правая сторона вверх до черты) и два кольца сверху. Габарит с линией 19,5 × 19,5 по центру квадрата.
Path _calendar() => Path()
  // заголовочная черта и корпус со скруглёнными углами
  ..moveTo(3.5, 12)
  ..lineTo(20.5, 12)
  ..lineTo(20.5, 10)
  ..quadraticBezierTo(20.5, 7, 17.5, 7)
  ..lineTo(6.5, 7)
  ..quadraticBezierTo(3.5, 7, 3.5, 10)
  ..lineTo(3.5, 17.5)
  ..quadraticBezierTo(3.5, 20.5, 6.5, 20.5)
  ..lineTo(17.5, 20.5)
  ..quadraticBezierTo(20.5, 20.5, 20.5, 17.5)
  ..lineTo(20.5, 12)
  // кольца
  ..moveTo(8, 3.5)
  ..lineTo(8, 8.5)
  ..moveTo(16, 3.5)
  ..lineTo(16, 8.5);

/// Щит (один замкнутый контур): верх с лёгким выгибом, прямые бока, низ острием; по оси линии 13,3 × 15,8, видимый размер с
/// линией 15,8 × 18,2 по центру.
Path _shield() => Path()
  ..moveTo(12, 4.215)
  ..cubicTo(9.91, 5.735, 7.63, 6.495, 5.35, 6.59)
  ..lineTo(5.35, 11.625)
  ..cubicTo(5.35, 15.805, 8.2, 18.655, 12, 19.985)
  ..cubicTo(15.8, 18.655, 18.65, 15.805, 18.65, 11.625)
  ..lineTo(18.65, 6.59)
  ..cubicTo(16.37, 6.495, 14.09, 5.735, 12, 4.215)
  ..close();

/// Галочка внутри щита (один контур, линия [moneyLoaderCheckStrokeUnits]).
Path _shieldCheck() => Path()
  ..moveTo(8.77, 12.29)
  ..lineTo(11.145, 14.665)
  ..lineTo(15.42, 9.725);

/// Штрих для рисования: контур, дорисованный до нужной длины, и его толщина в единицах квадрата.
class _Stroke {
  const _Stroke(this.path, this.width);

  final Path path;
  final double width;
}

/// Часть знака: один или несколько контуров одной толщины, показываемая на размере рисунка от [minSide] (включительно) до
/// [belowSide] (не включая). Так буквы «AI» тоньше на крупном размере и толще на мелком (один и тот же путь двух частей).
class _Part {
  const _Part(
    this.path, {
    this.width = moneyLoaderStrokeUnits,
    this.minSide = 0,
    this.belowSide = double.infinity,
  });

  final Path path;
  final double width;
  final double minSide;
  final double belowSide;

  bool shownAt(double side) => side >= minSide && side < belowSide;
}

/// Знак с измеренными контурами: `PathMetric` считается один раз на процесс и используется на каждом кадре. Части идут по
/// порядку, каждая со своей толщиной; на размере рисунка показываются только части, видимые на нём.
class _Glyph {
  _Glyph(this.parts)
    : metrics = [for (final p in parts) p.path.computeMetrics().toList()];

  final List<_Part> parts;
  final List<List<PathMetric>> metrics;

  Iterable<int> _shown(double side) sync* {
    for (var i = 0; i < parts.length; i++) {
      if (parts[i].shownAt(side)) yield i;
    }
  }

  /// Длина контуров знака, видимых на размере [side].
  double length(double side) => [
    for (final i in _shown(side))
      for (final m in metrics[i]) m.length,
  ].fold<double>(0, (a, b) => a + b);

  /// Число контуров знака, видимых на размере [side].
  int contourCount(double side) =>
      [for (final i in _shown(side)) metrics[i].length]
          .fold<int>(0, (a, b) => a + b);

  /// Контуры, дорисованные до доли [progress] общей длины (по порядку частей и контуров).
  List<_Stroke> drawn(double progress, double side) {
    var left = length(side) * progress.clamp(0.0, 1.0);
    final out = <_Stroke>[];
    for (final i in _shown(side)) {
      for (final m in metrics[i]) {
        if (left < moneyLoaderMinStroke) return out;
        final part = math.min(left, m.length);
        out.add(_Stroke(m.extractPath(0, part), parts[i].width));
        left -= part;
      }
    }
    return out;
  }
}

/// Толщина линии в единицах квадрата 24 × 24, в котором нарисованы знаки, то есть доля размера виджета: 2,5 / 24 ≈ 10,4%.
/// Предел слипания 3,0: расстояние между осями перекладины и чаши ₽ 3,5, при толщине 3,0 и выше зазор меньше половины единицы;
/// у 2,5 зазор 1,0 единицы, на 20 pt это 0,83 px. Концы и стыки скруглены.
const double moneyLoaderStrokeUnits = 2.5;

/// Толщина столбиков диаграммы (отдельная у этого знака): круглые концы, ширина столбика 3,2.
const double moneyLoaderBarStrokeUnits = 3.2;

/// Толщина букв «AI» в квадрате на размере не меньше [moneyLoaderLetterThinMinSide]; на мельче буквы толще
/// ([moneyLoaderLetterThickStrokeUnits]).
const double moneyLoaderLetterStrokeUnits = 1.5;

/// Толщина букв «AI» на размере мельче [moneyLoaderLetterThinMinSide]: на 20 pt линия 1,5 даёт полупрозрачные полосы (например,
/// «I» двумя бледными столбцами пикселей), 2,0 читается.
const double moneyLoaderLetterThickStrokeUnits = 2.0;

/// Наименьший размер рисунка (сторона квадрата в логических пикселях), с которого буквы «AI» рисуются тонкой линией 1,5; ниже
/// них та же форма толщиной 2,0. Подобрано по PNG: на 20 и 24 px тонкие буквы бледнеют, с 28 px читаются.
const double moneyLoaderLetterThinMinSide = 28;

/// Толщина галочки в щите: тоньше основной линии.
const double moneyLoaderCheckStrokeUnits = 1.8;

/// Дорисованный штрих короче этой длины (в единицах квадрата) не рисуется: круглый конец нулевой длины оставил бы «точку».
const double moneyLoaderMinStroke = 0.001;

/// Размер квадрата, в котором нарисованы знаки.
const double _glyphBox = 24;

/// Размер рисунка, при котором считаются хуки тестов по умолчанию (крупный, как в предпросмотре).
const double _testSide = 160;

final List<_Glyph> _glyphs = [
  _Glyph([_Part(_rouble())]),
  _Glyph([
    _Part(_chartAxes()),
    _Part(_bars(), width: moneyLoaderBarStrokeUnits),
  ]),
  _Glyph([
    _Part(_aiSquare()),
    _Part(
      _aiLetters(),
      width: moneyLoaderLetterStrokeUnits,
      minSide: moneyLoaderLetterThinMinSide,
    ),
    _Part(
      _aiLetters(),
      width: moneyLoaderLetterThickStrokeUnits,
      belowSide: moneyLoaderLetterThinMinSide,
    ),
  ]),
  _Glyph([_Part(_calendar())]),
  _Glyph([
    _Part(_shield()),
    _Part(_shieldCheck(), width: moneyLoaderCheckStrokeUnits),
  ]),
];

/// Контуры знака [glyph] (0…4: ₽, диаграмма, «AI», календарь, щит) в квадрате 24 × 24, каждая часть по одному разу (буквы «AI» в
/// одной толщине): для других виджетов, которые рисуют те же знаки своей линией (фон `DriftingIconsBackground`). Объекты общие,
/// менять их нельзя.
List<Path> moneyLoaderGlyphPaths(int glyph) => [
  for (final i in _glyphs[glyph]._shown(_testSide))
    _glyphs[glyph].parts[i].path,
];

/// Число контуров у знака по порядку набора на крупном размере (₽ — 2, диаграмма — 4: оси и три столбика, «AI» в квадрате — 4,
/// календарь — 3, щит — 2); нужно тестам.
List<int> get moneyLoaderContourCounts => [
  for (final g in _glyphs) g.contourCount(_testSide),
];

/// Число контуров у знака по порядку набора при размере рисунка [side].
List<int> moneyLoaderContourCountsAt(double side) => [
  for (final g in _glyphs) g.contourCount(side),
];

/// Суммарная длина контуров знака [glyph], дорисованных до [progress] на размере [side] (для тестов: штрих идёт по длине, а не
/// по числу контуров).
@visibleForTesting
double moneyLoaderDrawnLength(
  int glyph,
  double progress, {
  double side = _testSide,
}) => _glyphs[glyph]
    .drawn(progress, side)
    .fold<double>(
      0,
      (sum, stroke) =>
          sum +
          stroke.path.computeMetrics().fold<double>(0, (a, m) => a + m.length),
    );

/// Полная длина всех контуров знака [glyph], видимых на размере [side].
@visibleForTesting
double moneyLoaderGlyphLength(int glyph, {double side = _testSide}) =>
    _glyphs[glyph].length(side);

/// Длины контуров знака [glyph] по порядку, видимых на размере [side] (для тестов границы между контурами).
@visibleForTesting
List<double> moneyLoaderContourLengths(int glyph, {double side = _testSide}) =>
    [
      for (final i in _glyphs[glyph]._shown(side))
        for (final m in _glyphs[glyph].metrics[i]) m.length,
    ];

/// Рисует один кадр: знак [glyph] штрихом до [progress]. Прогресс 0 ничего не рисует. Какие части знака видны (буквы «AI»
/// тонкие или толстые), зависит от размера рисунка.
class MoneyLoaderPainter extends CustomPainter {
  MoneyLoaderPainter({required this.frame, required this.color, super.repaint});

  /// Кадр берётся при каждой перерисовке (по контроллеру), а не при создании.
  final MoneyLoaderFrame Function() frame;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final f = frame();
    if (f.progress <= 0) return;
    final strokes = _glyphs[f.glyph].drawn(f.progress, size.shortestSide);
    // штрих короче порога: ни контура, ни сохранения холста
    if (strokes.isEmpty) {
      return;
    }
    final scale = size.shortestSide / _glyphBox;
    canvas.save();
    canvas.scale(scale);
    final paints = <double, Paint>{};
    for (final stroke in strokes) {
      final paint = paints.putIfAbsent(
        stroke.width,
        () => Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = stroke
              .width // в единицах холста, который уже растянут на scale: толщина пропорциональна размеру
          ..color = color,
      );
      canvas.drawPath(stroke.path, paint);
    }
    canvas.restore();
  }

  @override
  // Кадр берётся из замыкания, которое пересоздаётся вместе с виджетом (смена режима, цвета): перерисовать надо всегда, ticks идут через repaint.
  bool shouldRepaint(MoneyLoaderPainter old) => true;
}

// ---- размеры индикатора по местам (логические пиксели при обычном шрифте); при крупном шрифте растут вместе с текстом, но не
// дальше своего предела (второе число пары): так индикатор не раздувает кнопку, карточку и экран.

/// Заставка и блокировка: индикатор один на весь экран.
const double moneyLoaderSizeScreen = 72;
const double moneyLoaderMaxScreen = 96;

/// Внутри кнопки на месте её надписи («Войти»): кнопка не должна раздуваться.
const double moneyLoaderSizeInButton = 28;
const double moneyLoaderMaxInButton = 40;

/// На месте самой кнопки (высота места 52, например «Проверить оплату»).
const double moneyLoaderSizeSlot = 40;
const double moneyLoaderMaxSlot = 52;

/// В кружке вытягивания «потяни для обновления».
const double moneyLoaderSizePull = 32;
const double moneyLoaderMaxPull = 40;

/// Индикатор загрузки: ₽, диаграмма, «AI» в квадрате, календарь и щит с галочкой по очереди рисуются штрихом и стираются в обратную сторону
/// (цикл 10 с, по 2 с на знак). Цикл каждого экземпляра ВСЕГДА начинается с ₽ в момент его первого кадра: время отсчитывается от
/// первого тика собственного тикера, а не от часов кадров и не от создания виджета (долгий первый кадр, глушение тикера скрытой
/// вкладкой или экраном под другим экраном фазу не сдвигают). Один тикер на виджет, рисунок в `RepaintBoundary`. Анимация идёт,
/// только пока экран виден (`TickerMode` глушит тикер; при возобновлении цикл снова с ₽); при «Уменьшить движение»
/// (`MediaQuery.disableAnimations`) и при выключенной настройке [moneyLoaderAnimationsEnabled] тикера нет вовсе, виден статичный ₽.
/// Для чтения с экрана одна подпись [moneyLoaderLabel], рисунок вне семантики.
class MoneyLoader extends StatefulWidget {
  const MoneyLoader({super.key, this.size = 28, this.maxSize, this.color});

  /// Заставка и блокировка ([moneyLoaderSizeScreen]).
  const MoneyLoader.screen({super.key, this.color})
    : size = moneyLoaderSizeScreen,
      maxSize = moneyLoaderMaxScreen;

  /// Внутри кнопки ([moneyLoaderSizeInButton]).
  const MoneyLoader.inButton({super.key, this.color})
    : size = moneyLoaderSizeInButton,
      maxSize = moneyLoaderMaxInButton;

  /// На месте кнопки ([moneyLoaderSizeSlot]).
  const MoneyLoader.slot({super.key, this.color})
    : size = moneyLoaderSizeSlot,
      maxSize = moneyLoaderMaxSlot;

  /// В кружке «потяни для обновления» ([moneyLoaderSizePull]).
  const MoneyLoader.pull({super.key, this.color})
    : size = moneyLoaderSizePull,
      maxSize = moneyLoaderMaxPull;

  /// Размер при обычном шрифте; при крупном растёт вместе с текстом, но не дальше масштаба 2,0 и не дальше [maxSize].
  final double size;

  /// Наибольший размер при крупном шрифте; без него предел только масштаб 2,0.
  final double? maxSize;

  /// Цвет штриха; по умолчанию цвет индикаторов темы.
  final Color? color;

  @override
  State<MoneyLoader> createState() => _MoneyLoaderState();
}

class _MoneyLoaderState extends State<MoneyLoader>
    with TickerProviderStateMixin {
  Ticker? _ticker;

  /// Время от первого тика (после создания тикера или после возврата из глушения): по нему считается кадр.
  final ValueNotifier<Duration> _phase = ValueNotifier(Duration.zero);

  /// Отсчёт тикера в момент первого тика цикла; `null`, пока тика не было: следующий тик станет началом цикла.
  Duration? _origin;
  bool _tickerEnabled = true;

  bool get _animate =>
      moneyLoaderAnimationsEnabled && !MediaQuery.disableAnimationsOf(context);

  void _onTick(Duration elapsed) {
    _origin ??= elapsed;
    _phase.value = elapsed - _origin!;
  }

  void _restart() {
    _origin = null;
    _phase.value = Duration.zero;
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
    // тикер был заглушен (вкладка или экран скрыты) и снова включён: часы тикера шли всё это время, цикл начинаем заново с ₽
    final enabled = TickerMode.valuesOf(context).enabled;
    if (enabled && !_tickerEnabled) _restart();
    _tickerEnabled = enabled;
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color =
        widget.color ??
        Theme.of(context).progressIndicatorTheme.color ??
        Theme.of(context).colorScheme.primary;
    final scaled = scaledIconSize(context, widget.size);
    final cap = widget.maxSize;
    final side = cap == null ? scaled : math.min(scaled, cap);
    final animated = _ticker != null;
    final painter = MoneyLoaderPainter(
      frame: animated
          ? () => moneyLoaderFrameAt(_phase.value)
          : () => const MoneyLoaderFrame(0, 1),
      color: color,
      repaint: animated ? _phase : null,
    );
    return Semantics(
      label: moneyLoaderLabel,
      container: true,
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: SizedBox.square(
            dimension: side,
            child: CustomPaint(painter: painter),
          ),
        ),
      ),
    );
  }
}
