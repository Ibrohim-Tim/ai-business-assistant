import 'package:flutter/material.dart' as m show Text;
import 'package:flutter/widgets.dart';

import '../core/format/amount_mask.dart';
import '../core/format/money.dart' show formatWholeRubles;

/// Включено ли «Скрывать суммы»: один раз над всем приложением (`MaterialApp.builder`), читается при показе. Пока значение не
/// менялось, зависимые виджеты не пересобираются; при смене пересобираются все, кто его читал.
class AmountMaskScope extends InheritedWidget {
  const AmountMaskScope({
    super.key,
    required this.hidden,
    required super.child,
  });

  final bool hidden;

  /// Суммы скрыты (вне области действия — нет). Читающий виджет подписывается на изменение.
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AmountMaskScope>()?.hidden ??
      false;

  @override
  bool updateShouldNotify(AmountMaskScope oldWidget) =>
      hidden != oldWidget.hidden;
}

extension AmountMaskContext on BuildContext {
  /// Текст для показа: при включённом «Скрывать суммы» все суммы в нём заменены на «•••».
  String masked(String text) =>
      AmountMaskScope.of(this) ? maskAmounts(text) : text;

  /// Целые рубли без копеек для показа: «1 381 581 ₽» или «•••» при «Скрывать суммы».
  String maskedRubles(int kopecks) => masked(formatWholeRubles(kopecks));
}

/// Тот же `Text`, но суммы в тексте и в подписи для диктора скрываются, когда включено «Скрывать суммы». Все экраны с деньгами берут
/// этот класс вместо `Text` из `material.dart` (охрана `test/app/masked_text_guard_test.dart`). Ключ ставится на настоящий `Text`
/// внутри, поэтому поиск по ключу и `tester.widget<Text>` работают как раньше. [mask] выключает скрытие для постоянных подписей
/// интерфейса, в которых число с рублём не данные («Крупные, от 100 тыс. ₽»).
class Text extends StatelessWidget {
  // Ключ нарочно уходит на внутренний `Text`, а не в super (см. описание класса), поэтому правило о ключе здесь не применяется.
  // ignore: use_key_in_widget_constructors
  const Text(
    String this.data, {
    Key? key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.locale,
    this.softWrap,
    this.overflow,
    this.textScaler,
    this.maxLines,
    this.semanticsLabel,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
    this.mask = true,
  }) : textSpan = null,
       _innerKey = key;

  // ignore: use_key_in_widget_constructors
  const Text.rich(
    InlineSpan this.textSpan, {
    Key? key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.locale,
    this.softWrap,
    this.overflow,
    this.textScaler,
    this.maxLines,
    this.semanticsLabel,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
    this.mask = true,
  }) : data = null,
       _innerKey = key;

  final String? data;
  final InlineSpan? textSpan;
  final TextStyle? style;
  final StrutStyle? strutStyle;
  final TextAlign? textAlign;
  final TextDirection? textDirection;
  final Locale? locale;
  final bool? softWrap;
  final TextOverflow? overflow;
  final TextScaler? textScaler;
  final int? maxLines;
  final String? semanticsLabel;
  final TextWidthBasis? textWidthBasis;
  final TextHeightBehavior? textHeightBehavior;
  final Color? selectionColor;
  final bool mask;
  final Key? _innerKey;

  @override
  Widget build(BuildContext context) {
    final hide = mask && AmountMaskScope.of(context);
    final label = semanticsLabel;
    final shownLabel = hide && label != null ? maskAmounts(label) : label;
    final text = data;
    if (text != null) {
      return m.Text(
        hide ? maskAmounts(text) : text,
        key: _innerKey,
        style: style,
        strutStyle: strutStyle,
        textAlign: textAlign,
        textDirection: textDirection,
        locale: locale,
        softWrap: softWrap,
        overflow: overflow,
        textScaler: textScaler,
        maxLines: maxLines,
        semanticsLabel: shownLabel,
        textWidthBasis: textWidthBasis,
        textHeightBehavior: textHeightBehavior,
        selectionColor: selectionColor,
      );
    }
    final span = textSpan!;
    return m.Text.rich(
      hide ? maskSpan(span) : span,
      key: _innerKey,
      style: style,
      strutStyle: strutStyle,
      textAlign: textAlign,
      textDirection: textDirection,
      locale: locale,
      softWrap: softWrap,
      overflow: overflow,
      textScaler: textScaler,
      maxLines: maxLines,
      semanticsLabel: shownLabel,
      textWidthBasis: textWidthBasis,
      textHeightBehavior: textHeightBehavior,
      selectionColor: selectionColor,
    );
  }
}

/// Копия дерева фрагментов текста, в которой суммы заменены на «•••» (текст и подпись для диктора каждого фрагмента). Сумма, разбитая
/// между соседними фрагментами, не находится: формат приложения кладёт сумму в один фрагмент.
InlineSpan maskSpan(InlineSpan span) {
  if (span is! TextSpan) return span;
  final text = span.text;
  final label = span.semanticsLabel;
  return TextSpan(
    text: text == null ? null : maskAmounts(text),
    children: span.children?.map(maskSpan).toList(),
    style: span.style,
    recognizer: span.recognizer,
    mouseCursor: span.mouseCursor,
    onEnter: span.onEnter,
    onExit: span.onExit,
    semanticsLabel: label == null ? null : maskAmounts(label),
    locale: span.locale,
    spellOut: span.spellOut,
  );
}
