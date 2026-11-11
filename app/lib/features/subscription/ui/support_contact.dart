import 'package:flutter/material.dart';

/// Минимальная высота области нажатия контакта: больше нормы iOS (44 pt) и Android (48 dp).
const double supportContactMinHeight = 48;

/// Контакт поддержки: выделяемый текст (`SelectableText`) с переносом по словам, без ссылок.
///
/// У выделяемого текста в дереве семантики есть действие «долгое нажатие», поэтому проверка размера области нажатия
/// считает его элементом управления, а однострочный контакт выше 21 pt (при масштабе 1,0), и проверка не проходит.
/// Одна лишь обёртка `ConstrainedBox` область не увеличивает: узел семантики берёт размер самого поля. Поэтому поле
/// лежит в `Semantics(container: true)` с минимальной высотой [supportContactMinHeight]: узел поля вбирается в
/// контейнер, а у того область нажатия не меньше 48. Текст прижат к левому верху, поэтому он остаётся там, где был;
/// длинный контакт выше 48 не меняется вовсе.
class SupportContactText extends StatelessWidget {
  const SupportContactText({super.key, required this.contact, this.style});

  final String contact;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: supportContactMinHeight),
        child: Align(
          alignment: Alignment.topLeft,
          child: SelectableText(
            contact,
            key: const Key('support-contact'),
            style: style,
          ),
        ),
      ),
    );
  }
}
