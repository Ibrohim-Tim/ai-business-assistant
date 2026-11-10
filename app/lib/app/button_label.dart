import 'package:flutter/material.dart';

/// Подпись кнопки: одна строка, которая уменьшается по ширине, только если слово не влезает (на крупном шрифте на узком
/// экране), и никогда не рвётся посреди слова. Масштаб текста пользователя не ограничивается: пока подпись влезает, она
/// растёт вместе с ним, а высота кнопки растёт с подписью (не ниже минимальной высоты кнопки из темы, цель касания не
/// меньше 44). Так должна быть устроена подпись каждой кнопки приложения (проверяет `button_labels_test.dart`).
class ButtonLabel extends StatelessWidget {
  const ButtonLabel(this.text, {super.key, this.alignment = Alignment.center});

  final String text;

  /// Где лежит подпись, если она уменьшена или кнопка шире неё (у строки списка слева).
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) =>
      FittedBox(fit: BoxFit.scaleDown, alignment: alignment, child: Text(text));
}
