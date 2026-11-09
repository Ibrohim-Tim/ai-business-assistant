import 'dart:typed_data';

/// Снимок считается пустым, если больше этой доли пикселей выборки одного цвета (белая заливка вместо экрана приложения:
/// приложение не рисовало кадры). Один и тот же порог на хосте (драйвер, пакет `image`) и в тесте на устройстве (`dart:ui`).
const double blankShareThreshold = 0.999;

/// Самый частый цвет в выборке пикселей RGBA (шаг [stride] по обеим осям) и его доля.
({double share, int color}) dominantColor(
  Uint8List rgba,
  int width,
  int height, {
  int stride = 4,
}) {
  final counts = <int, int>{};
  var total = 0;
  for (var y = 0; y < height; y += stride) {
    for (var x = 0; x < width; x += stride) {
      final i = (y * width + x) * 4;
      final color =
          (rgba[i] << 24) |
          (rgba[i + 1] << 16) |
          (rgba[i + 2] << 8) |
          rgba[i + 3];
      counts[color] = (counts[color] ?? 0) + 1;
      total++;
    }
  }
  if (total == 0) return (share: 0, color: 0);
  var best = 0;
  var bestColor = 0;
  counts.forEach((color, n) {
    if (n > best) {
      best = n;
      bestColor = color;
    }
  });
  return (share: best / total, color: bestColor);
}

bool isBlankShare(double share) => share > blankShareThreshold;

/// Цвет RGBA как `#RRGGBB`.
String hexColor(int rgba) =>
    '#${((rgba >> 8) & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// Сообщение о пустом снимке, одинаковое на хосте и в тесте.
String blankMessage(String name, double share, int color) =>
    'снимок «$name» пустой: ${(share * 100).toStringAsFixed(2)}% пикселей одного цвета ${hexColor(color)} '
    '(приложение не рисовало кадры?)';
