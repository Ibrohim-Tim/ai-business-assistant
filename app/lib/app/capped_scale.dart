import 'package:flutter/material.dart';

/// Предел масштаба текста заголовков (экранов, блоков, карточек) и шапки «Обзора». На максимальном системном шрифте (до 3,12)
/// самое длинное слово заголовка перестаёт влезать в ширину и рвётся посреди слова, а шапка занимает весь первый экран.
/// Основной текст и кнопки предела не имеют: они переносятся по словам и растут вместе с настройкой пользователя.
const double headingMaxTextScale = 2.0;

/// Текст внутри не крупнее [maxScale] (по умолчанию [headingMaxTextScale]); ниже предела растёт как обычно.
class CappedScale extends StatelessWidget {
  const CappedScale({
    super.key,
    required this.child,
    this.maxScale = headingMaxTextScale,
  });

  final Widget child;
  final double maxScale;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        textScaler: media.textScaler.clamp(maxScaleFactor: maxScale),
      ),
      child: child,
    );
  }
}

/// Размер значка рядом с текстом: растёт вместе с текстом, но не дальше [maxScale].
double scaledIconSize(
  BuildContext context,
  double size, {
  double maxScale = headingMaxTextScale,
}) =>
    MediaQuery.textScalerOf(context)
        .clamp(maxScaleFactor: maxScale)
        .scale(size);
