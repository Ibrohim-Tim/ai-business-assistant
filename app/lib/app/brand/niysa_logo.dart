import 'package:flutter/material.dart';

import '../brand.dart';
import '../theme.dart';
import 'niysa_paths.dart';

// Логотип Niysa v2: надпись целиком и монограмма «Ni». Контуры букв — `niysa_paths.dart` (Inter Display ExtraBold со скруглёнными
// углами, сгенерированы, руками не правятся; заливка `PathFillType.evenOdd` задана самим путём, поэтому рисуется он как есть, без
// подмены правила). Жёлтая плашка над «i» — «пилюля»: `RRect` с радиусом из констант (высота / 2), верх на уровне верха «N».
// У надписи плашка длинная, у монограммы короткая и симметричная над «ı»: у каждого рисунка свои константы плашки (`_Artwork`
// ниже), общей геометрии нет. Плашка всегда жёлтая бренда, цвет букв задаёт вызывающий (белый на бирюзовом, бирюзовый на светлом). Размер считается из ширины и пропорций рисунка; от масштаба шрифта
// (`textScale`) он не зависит. Чтение с экрана: одна подпись [appNameSpoken], рисунок вне семантики.

/// Описание рисунка: габариты и плашка в единицах шрифта (em = 1000), как в `niysa_paths.dart`.
class _Artwork {
  _Artwork({
    required this.width,
    required this.height,
    required this.barLeft,
    required this.barTop,
    required this.barWidth,
    required this.barHeight,
    required this.barRadius,
    required this.letters,
  });

  final double width;
  final double height;
  final double barLeft;
  final double barTop;
  final double barWidth;
  final double barHeight;
  final double barRadius;
  final Path Function() letters;

  /// Контуры букв: строятся один раз на рисунок (сотни отрезков), а не на каждый painter и каждый кадр. Путь не меняется.
  late final Path lettersPath = letters();

  RRect get bar => RRect.fromLTRBR(
    barLeft,
    barTop,
    barLeft + barWidth,
    barTop + barHeight,
    Radius.circular(barRadius),
  );
}

final _Artwork _wordmark = _Artwork(
  width: niysaWordmarkWidth,
  height: niysaWordmarkHeight,
  barLeft: niysaWordmarkBarLeft,
  barTop: niysaWordmarkBarTop,
  barWidth: niysaWordmarkBarWidth,
  barHeight: niysaWordmarkBarHeight,
  barRadius: niysaWordmarkBarRadius,
  letters: niysaWordmarkLetters,
);

final _Artwork _monogram = _Artwork(
  width: niysaMonogramWidth,
  height: niysaMonogramHeight,
  barLeft: niysaMonogramBarLeft,
  barTop: niysaMonogramBarTop,
  barWidth: niysaMonogramBarWidth,
  barHeight: niysaMonogramBarHeight,
  barRadius: niysaMonogramBarRadius,
  letters: niysaMonogramLetters,
);

class _LogoPainter extends CustomPainter {
  _LogoPainter(this.art, this.color, this.barColor, this.drawBar)
    : _letters = art.lettersPath;

  final _Artwork art;
  final Color color;
  final Color barColor;

  /// Нарисовать плашку. Без неё рисуются одни буквы: плашку тогда ставит вызывающий (приветствие рисует на её месте шар).
  final bool drawBar;
  final Path _letters;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / art.width, size.height / art.height);
    // fillType (evenOdd) у `_letters` свой: просветы букв остаются дырами, Paint его не меняет
    canvas.drawPath(_letters, Paint()..color = color);
    if (drawBar) canvas.drawRRect(art.bar, Paint()..color = barColor);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LogoPainter old) =>
      old.art != art ||
      old.color != color ||
      old.barColor != barColor ||
      old.drawBar != drawBar;
}

class _Logo extends StatelessWidget {
  const _Logo({
    required this.art,
    required this.width,
    required this.color,
    required this.barColor,
    required this.drawBar,
  });

  final _Artwork art;
  final double width;
  final Color color;
  final Color barColor;
  final bool drawBar;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: appNameSpoken,
      image: true,
      excludeSemantics: true,
      child: SizedBox(
        width: width,
        height: width * art.height / art.width,
        child: CustomPaint(
          painter: _LogoPainter(art, color, barColor, drawBar),
        ),
      ),
    );
  }
}

/// Надпись «Niysa». Ширина [width] (по умолчанию [defaultWidth]), высота из пропорций рисунка. Не мельче [minWidth]: ниже
/// штрихи букв и плашка сливаются (охраны нет, правило в `DESIGN.md`, «Бренд»).
class NiysaWordmark extends StatelessWidget {
  const NiysaWordmark({
    super.key,
    this.width,
    this.color,
    this.barColor,
    this.drawBar = true,
  });

  static const double defaultWidth = 160;
  static const double minWidth = 72;

  /// Высота надписи шириной [width].
  static double heightFor(double width) =>
      width * niysaWordmarkHeight / niysaWordmarkWidth;

  /// Плашка надписи шириной [width] в её собственных координатах (левый верхний угол надписи — начало). Ровно этот прямоугольник
  /// рисует painter; приветствие ставит на него шар, который превращается в плашку.
  static Rect barRectFor(double width) {
    final k = width / niysaWordmarkWidth;
    return Rect.fromLTWH(
      niysaWordmarkBarLeft * k,
      niysaWordmarkBarTop * k,
      niysaWordmarkBarWidth * k,
      niysaWordmarkBarHeight * k,
    );
  }

  /// Радиус скругления плашки надписи шириной [width] (пилюля: высота / 2).
  static double barRadiusFor(double width) =>
      niysaWordmarkBarRadius * width / niysaWordmarkWidth;

  final double? width;

  /// Цвет букв; по умолчанию белый бренда.
  final Color? color;

  /// Цвет плашки над «i»; по умолчанию жёлтый бренда, менять незачем.
  final Color? barColor;

  /// Рисовать плашку (по умолчанию да). Без неё только буквы: на экране приветствия плашку «рисует» шар, пока он летит.
  final bool drawBar;

  @override
  Widget build(BuildContext context) => _Logo(
    art: _wordmark,
    width: width ?? defaultWidth,
    color: color ?? BrandColors.white,
    barColor: barColor ?? BrandColors.yellow,
    drawBar: drawBar,
  );
}

/// Монограмма «Ni». Ширина [width] (по умолчанию [defaultWidth]), высота из пропорций рисунка. Не мельче [minWidth].
class NiysaMonogram extends StatelessWidget {
  const NiysaMonogram({super.key, this.width, this.color, this.barColor});

  static const double defaultWidth = 64;
  static const double minWidth = 24;

  /// Высота монограммы шириной [width].
  static double heightFor(double width) =>
      width * niysaMonogramHeight / niysaMonogramWidth;

  final double? width;
  final Color? color;
  final Color? barColor;

  @override
  Widget build(BuildContext context) => _Logo(
    art: _monogram,
    width: width ?? defaultWidth,
    color: color ?? BrandColors.white,
    barColor: barColor ?? BrandColors.yellow,
    drawBar: true,
  );
}
