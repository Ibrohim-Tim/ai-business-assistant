import 'dart:ui';

import '../money_loader.dart';
import 'drifting_icons_layout.dart';

// Контуры знаков ленты в сетке 24 × 24. Первые пять берутся у индикатора `MoneyLoader` (те же контуры, рисуются здесь одной
// линией 1,6), остальные десять заданы SVG-путями и разбираются один раз при первом обращении (кэш `Path`).

/// Разбор SVG-пути (`d` из `<path>`): команды M, L, H, V, C, S, A, Z в обоих регистрах (строчные — относительные), неявное
/// повторение команды, числа слитно через минус и точку («7-1.3», «.01»). Других команд (Q, T) нет: бросает [FormatException].
Path parseSvgPath(String d) {
  final path = Path();
  final tokens = RegExp(
    r'([MmLlHhVvCcSsAaZz])|(-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)',
  ).allMatches(d).map((m) => m.group(1) ?? m.group(2)!).toList();
  // всё, что не команда и не число (кроме пробелов и запятых), — ошибка: иначе неподдержанная команда молча пропала бы
  final rest = d.replaceAll(
    RegExp(r'[MmLlHhVvCcSsAaZz]|-?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?|[\s,]'),
    '',
  );
  if (rest.isNotEmpty) {
    throw FormatException('в пути лишнее или неподдерживаемое: $rest');
  }
  var i = 0;
  var cx = 0.0, cy = 0.0; // текущая точка
  var sx = 0.0, sy = 0.0; // начало подконтура
  double? lastCx,
      lastCy; // вторая контрольная точка предыдущей кубической кривой (для S)
  String? cmd;

  double num() {
    if (i >= tokens.length) throw const FormatException('мало чисел в пути');
    return double.parse(tokens[i++]);
  }

  bool isCmd(String t) => RegExp(r'^[A-Za-z]$').hasMatch(t);

  while (i < tokens.length) {
    if (isCmd(tokens[i])) cmd = tokens[i++];
    if (cmd == null) throw const FormatException('путь не с команды');
    final rel = cmd == cmd.toLowerCase();
    final up = cmd.toUpperCase();
    if (up == 'Z') {
      path.close();
      cx = sx;
      cy = sy;
      lastCx = lastCy = null;
      continue;
    }
    switch (up) {
      case 'M':
        final x = num() + (rel ? cx : 0), y = num() + (rel ? cy : 0);
        path.moveTo(x, y);
        cx = sx = x;
        cy = sy = y;
        cmd = rel ? 'l' : 'L'; // следующие пары после M — линии
        lastCx = lastCy = null;
      case 'L':
        final x = num() + (rel ? cx : 0), y = num() + (rel ? cy : 0);
        path.lineTo(x, y);
        cx = x;
        cy = y;
        lastCx = lastCy = null;
      case 'H':
        final x = num() + (rel ? cx : 0);
        path.lineTo(x, cy);
        cx = x;
        lastCx = lastCy = null;
      case 'V':
        final y = num() + (rel ? cy : 0);
        path.lineTo(cx, y);
        cy = y;
        lastCx = lastCy = null;
      case 'C':
        final x1 = num() + (rel ? cx : 0), y1 = num() + (rel ? cy : 0);
        final x2 = num() + (rel ? cx : 0), y2 = num() + (rel ? cy : 0);
        final x = num() + (rel ? cx : 0), y = num() + (rel ? cy : 0);
        path.cubicTo(x1, y1, x2, y2, x, y);
        lastCx = x2;
        lastCy = y2;
        cx = x;
        cy = y;
      case 'S':
        final x1 = lastCx == null ? cx : 2 * cx - lastCx;
        final y1 = lastCy == null ? cy : 2 * cy - lastCy;
        final x2 = num() + (rel ? cx : 0), y2 = num() + (rel ? cy : 0);
        final x = num() + (rel ? cx : 0), y = num() + (rel ? cy : 0);
        path.cubicTo(x1, y1, x2, y2, x, y);
        lastCx = x2;
        lastCy = y2;
        cx = x;
        cy = y;
      case 'A':
        final rx = num(), ry = num();
        num(); // поворот эллипса: в наших знаках 0, не используется
        final large = num() != 0, sweep = num() != 0;
        final x = num() + (rel ? cx : 0), y = num() + (rel ? cy : 0);
        path.arcToPoint(
          Offset(x, y),
          radius: Radius.elliptical(rx, ry),
          largeArc: large,
          clockwise: sweep,
        );
        cx = x;
        cy = y;
        lastCx = lastCy = null;
      default:
        throw FormatException('команда не поддерживается: $cmd');
    }
  }
  return path;
}

Path _ellipse(double cx, double cy, double rx, double ry) =>
    Path()..addOval(Rect.fromLTRB(cx - rx, cy - ry, cx + rx, cy + ry));

Path _circle(double cx, double cy, double r) => _ellipse(cx, cy, r, r);

Path _rrect(double x, double y, double w, double h, double r) =>
    Path()..addRRect(RRect.fromLTRBR(x, y, x + w, y + h, Radius.circular(r)));

Path _join(List<Path> parts) {
  final out = Path();
  for (final p in parts) {
    out.addPath(p, Offset.zero);
  }
  return out;
}

/// SVG-пути двенадцати знаков, которых нет у индикатора (сетка 24 × 24, без заливки).
final Map<RibbonKind, String> ribbonGlyphSvg = {
  RibbonKind.coins: 'M5 6.5v5c0 1.7 3.1 3 7 3s7-1.3 7-3v-5M5 11.5v5c0 1.7 3.1 3 7 3s7-1.3 7-3v-5',
  RibbonKind.wallet: 'M5.5 6l9-2.5v2.5M21 12h-4.2a1.7 1.7 0 0 0 0 3.4H21',
  RibbonKind.receipt: 'M6 3h12v18l-3-2-3 2-3-2-3 2zM9 8h6M9 12h6',
  RibbonKind.percent: 'M18 6L6 18',
  RibbonKind.pie: 'M12 3v9h9M20.6 15.5A9 9 0 1 1 8.5 3.4',
  RibbonKind.growth: 'M3 17l6-6 4 4 8-8M15 7h6v6',
  RibbonKind.card: 'M3 10h18M7 15h4',
  RibbonKind.calculator:
      'M8.5 7.5h7M9 12h.01M12 12h.01M15 12h.01M9 16h.01M12 16h.01M15 16h.01',
  RibbonKind.store: 'M4 9l1.5-5h13L20 9M4 9a2.7 2.7 0 0 0 5.3 0 2.7 2.7 0 0 0 5.4 0A2.7 2.7 0 0 0 20 9M5 12v8h14v-8M10 20v-4h4v4',
  // коробка: корпус (два контура: грани и ребро между гранями с вертикальным ребром), затем скотч (три контура): две линии ленты по
  // крышке и вниз по правой боковине на 30% её высоты (3 из 10) и короткая черта, закрывающая нижний край ленты (параллельна ребру
  // между крышкой и правой гранью). Концы линий лежат на рёбрах: сверху на левом ребре крышки, перелом на ребре между крышкой и
  // правой гранью.
  RibbonKind.box: 'M12 2.5l8.5 4.5v10L12 21.5 3.5 17V7zM3.5 7L12 11.5 20.5 7M12 11.5v10M6.6 5.35l8.5 4.5v3M8.9 4.15l8.5 4.5v3M15.1 12.85l2.3-1.2',
  // пакет покупки: корпус с закруглёнными нижними углами и ручка
  RibbonKind.bag: 'M5.2 8.5h13.6l.9 10.8a1.5 1.5 0 0 1-1.5 1.7H5.8a1.5 1.5 0 0 1-1.5-1.7zM9 10.5V7a3 3 0 0 1 6 0v3.5',
  // машина доставки: кабина (кузов и колёса в `_ribbonShapes`)
  RibbonKind.truck: 'M14 9h4l3 3.5V16h-7z',
};

/// Круги, прямоугольники и эллипсы знаков (в SVG это `<circle>`, `<rect>`, `<ellipse>`).
final Map<RibbonKind, List<Path>> _ribbonShapes = {
  RibbonKind.coins: [_ellipse(12, 6.5, 7, 3)],
  RibbonKind.wallet: [_rrect(3, 6, 18, 13, 3)],
  RibbonKind.percent: [_circle(7.5, 7.5, 2.5), _circle(16.5, 16.5, 2.5)],
  RibbonKind.card: [_rrect(3, 5, 18, 14, 3)],
  RibbonKind.calculator: [_rrect(5, 3, 14, 18, 3)],
  // кузов и два колеса
  RibbonKind.truck: [
    _rrect(2, 6, 12, 10, 2),
    _circle(7, 17.5, 2),
    _circle(17, 17.5, 2),
  ],
};

/// Знаки индикатора по порядку плитки: ₽, диаграмма, «AI», календарь, щит (индексы 0…4 у `MoneyLoader`).
const Map<RibbonKind, int> _loaderGlyph = {
  RibbonKind.rouble: 0,
  RibbonKind.chart: 1,
  RibbonKind.ai: 2,
  RibbonKind.calendar: 3,
  RibbonKind.shield: 4,
};

final Map<RibbonKind, Path> _cache = {};

/// Контур знака в сетке 24 × 24: строится один раз и дальше берётся из кэша. Менять его нельзя (общий объект).
Path ribbonGlyphPath(RibbonKind kind) => _cache.putIfAbsent(kind, () {
  final loader = _loaderGlyph[kind];
  if (loader != null) return _join(moneyLoaderGlyphPaths(loader));
  return _join([...?_ribbonShapes[kind], parseSvgPath(ribbonGlyphSvg[kind]!)]);
});

/// Все 17 контуров (проверка полноты и границ в тестах).
List<Path> ribbonGlyphPaths() => [
  for (final k in RibbonKind.values) ribbonGlyphPath(k),
];

/// Сторона сетки знаков.
const double ribbonGlyphGrid = 24;
