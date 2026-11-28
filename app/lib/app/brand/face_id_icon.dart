import 'package:flutter/widgets.dart';

// Значок Face ID, нарисованный путями (сетка 48, штрих 3 с круглыми концами): четыре угла, глаза, нос, улыбка. Файлов SF Symbols нет.

/// Описание значка в виде SVG-команд сетки 48 (абсолютные и относительные M, V, H, h, v, a, c, s).
const List<String> faceIdIconCommands = [
  'M6 16V12a6 6 0 0 1 6-6h4',
  'M32 6h4a6 6 0 0 1 6 6v4',
  'M42 32v4a6 6 0 0 1-6 6h-4',
  'M16 42h-4a6 6 0 0 1-6-6v-4',
  'M17 19v4',
  'M31 19v4',
  'M24 18v8a2 2 0 0 1-2 2',
  'M17 32c2 2.5 4.2 3.5 7 3.5s5-1 7-3.5',
];

const double faceIdGrid = 48;
const double faceIdStroke = 3;

/// Разбор одной строки команд в [Path] (поддерживаются M, V, H, h, v, a, c, s; координаты в сетке 48).
Path parseIconPath(String d) {
  final tokens = RegExp(r'[A-Za-z]|-?\d*\.?\d+')
      .allMatches(d)
      .map((m) => m.group(0)!)
      .toList();
  final path = Path();
  var i = 0;
  var x = 0.0, y = 0.0;
  double? cx, cy; // последняя вторая контрольная точка для `s`
  double n() => double.parse(tokens[i++]);
  String cmd = '';
  while (i < tokens.length) {
    if (RegExp(r'^[A-Za-z]$').hasMatch(tokens[i])) cmd = tokens[i++];
    switch (cmd) {
      case 'M':
        x = n();
        y = n();
        path.moveTo(x, y);
        cx = null;
      case 'V':
        y = n();
        path.lineTo(x, y);
        cx = null;
      case 'H':
        x = n();
        path.lineTo(x, y);
        cx = null;
      case 'h':
        x += n();
        path.lineTo(x, y);
        cx = null;
      case 'v':
        y += n();
        path.lineTo(x, y);
        cx = null;
      case 'a':
        final rx = n();
        final ry = n();
        n(); // поворот
        final large = n() != 0;
        final sweep = n() != 0;
        x += n();
        y += n();
        path.arcToPoint(
          Offset(x, y),
          radius: Radius.elliptical(rx, ry),
          largeArc: large,
          clockwise: sweep,
        );
        cx = null;
      case 'c':
        final x1 = x + n(), y1 = y + n(), x2 = x + n(), y2 = y + n();
        final ex = x + n(), ey = y + n();
        path.cubicTo(x1, y1, x2, y2, ex, ey);
        cx = x2;
        cy = y2;
        x = ex;
        y = ey;
      case 's':
        final x2 = x + n(), y2 = y + n();
        final ex = x + n(), ey = y + n();
        final x1 = cx == null ? x : 2 * x - cx;
        final y1 = cx == null ? y : 2 * y - cy!;
        path.cubicTo(x1, y1, x2, y2, ex, ey);
        cx = x2;
        cy = y2;
        x = ex;
        y = ey;
      default:
        throw FormatException('команда $cmd не поддерживается');
    }
  }
  return path;
}

/// Весь значок одним путём (сетка 48).
Path faceIdIconPath() {
  final path = Path();
  for (final d in faceIdIconCommands) {
    path.addPath(parseIconPath(d), Offset.zero);
  }
  return path;
}

class _FaceIdPainter extends CustomPainter {
  const _FaceIdPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / faceIdGrid;
    canvas.scale(k);
    canvas.drawPath(
      faceIdIconPath(),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = faceIdStroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_FaceIdPainter old) => old.color != color;
}

/// Значок Face ID стороной [size] цвета [color].
class FaceIdIcon extends StatelessWidget {
  const FaceIdIcon({super.key, required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _FaceIdPainter(color)),
    ),
  );
}
