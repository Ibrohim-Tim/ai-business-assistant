import 'dart:ui';

import 'package:app/app/brand/face_id_icon.dart';
import 'package:flutter_test/flutter_test.dart';

// Значок Face ID как путь: разбор команд сетки 48, границы значка, отказ на незнакомой команде.

void main() {
  test('каждая из восьми частей разбирается и лежит внутри сетки 48', () {
    expect(faceIdIconCommands, hasLength(8));
    for (final d in faceIdIconCommands) {
      final b = parseIconPath(d).getBounds();
      expect(b.width + b.height, greaterThan(0), reason: d);
      expect(b.left, greaterThanOrEqualTo(0), reason: d);
      expect(b.top, greaterThanOrEqualTo(0), reason: d);
      expect(b.right, lessThanOrEqualTo(faceIdGrid), reason: d);
      expect(b.bottom, lessThanOrEqualTo(faceIdGrid), reason: d);
    }
  });

  test(
    'весь значок: от угла до угла сетки с полем, симметричен по горизонтали',
    () {
      final b = faceIdIconPath().getBounds();
      expect(b.left, closeTo(6, 0.01));
      expect(b.right, closeTo(42, 0.01));
      expect(b.top, closeTo(6, 0.01));
      expect(b.bottom, closeTo(42, 0.01));
      expect(faceIdStroke, 3);
    },
  );

  test('команды: M, V, H, h, v дают отрезки с точными концами', () {
    final b = parseIconPath('M2 3H10V9h-4v-2').getBounds();
    expect(b, const Rect.fromLTRB(2, 3, 10, 9));
  });

  test('относительная кривая сдвигается от текущей точки', () {
    final b = parseIconPath('M10 10c0 0 5 0 5 5').getBounds();
    expect(b.left, closeTo(10, 1e-9));
    expect(b.right, closeTo(15, 1e-9));
    expect(b.bottom, closeTo(15, 1e-9));
  });

  test('s отражает прежнюю контрольную точку, без неё берёт текущую', () {
    final b = parseIconPath('M0 0s4 0 4 4').getBounds();
    expect(b.right, closeTo(4, 1e-9));
    expect(b.bottom, closeTo(4, 1e-9));
  });

  test('дуга приходит в заданную точку', () {
    final p = parseIconPath('M0 0a6 6 0 0 1 6 6');
    final end = p
        .computeMetrics()
        .first
        .getTangentForOffset(p.computeMetrics().first.length)!
        .position;
    expect(end.dx, closeTo(6, 1e-6));
    expect(end.dy, closeTo(6, 1e-6));
  });

  test('незнакомая команда не молчит', () {
    expect(() => parseIconPath('M0 0L5 5'), throwsFormatException);
    expect(() => parseIconPath('M0 0z'), throwsFormatException);
  });
}
