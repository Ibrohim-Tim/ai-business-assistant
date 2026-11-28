import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import '../../../app/theme.dart';
import '../domain/activation_code.dart';
import 'auth_messages.dart';

// Поле кода ячейками: 12 ячеек тремя группами по 4. Под ячейками один настоящий невидимый TextField с тем же контроллером,
// форматтером и правилами, что были: он принимает ввод, вставку с клавиатуры и автозаполнение, отдаёт семантику; ячейки только
// рисуют набранное. Нажатие на ряд фокусирует поле (курсор всегда в конце, стирание с конца), долгое нажатие показывает меню
// «Вставить».

/// Расстояния между ячейками в группе и между группами, pt.
const double codeCellGap = 4;
const double codeGroupGap = 10;

/// Радиус ячейки и толщина рамки (у активной толще).
const double codeCellRadius = 10;
const double codeCellBorder = 1;
const double codeCellActiveBorder = 1.5;

/// Высота ячейки: 52, на экранах уже [codeCellNarrowScreen] — 48.
const double codeCellHeightNormal = 52;
const double codeCellHeightNarrow = 48;
const double codeCellNarrowScreen = 360;

/// Ячейка не уже этого на самом узком экране (320 pt).
const double codeCellMinWidth = 16;

/// Предел масштаба текста внутри ячейки и размер символа.
const double codeCellMaxTextScale = 1.3;
const double codeCellFontSize = 20;

/// Появление символа: масштаб 0,9 → 1 за 90 мс; мигание курсора: полупериод 530 мс.
const Duration codeCellAppear = Duration(milliseconds: 90);
const double codeCellAppearFrom = 0.9;
const Duration codeCursorHalfPeriod = Duration(milliseconds: 530);

/// Подсказка поля для чтения с экрана.
const String codeFieldSemanticsHint = '12 символов';

/// Высота ячейки на экране шириной [screenWidth].
double codeCellHeightFor(double screenWidth) =>
    screenWidth < codeCellNarrowScreen
    ? codeCellHeightNarrow
    : codeCellHeightNormal;

/// Ширина ячейки в ряду шириной [rowWidth]: ряд занимает всю ширину, поэтому левый и правый отступы равны.
double codeCellWidth(double rowWidth) =>
    (rowWidth - 2 * codeGroupGap - (activationCodeLength - 3) * codeCellGap) /
    activationCodeLength;

/// Символы кода без дефисов по порядку, не больше 12: по одному на ячейку.
List<String> codeCellChars(String text) {
  final normalized = normalizeActivationCode(text);
  return normalized.runes
      .take(activationCodeLength)
      .map(String.fromCharCode)
      .toList();
}

/// Значение поля для чтения с экрана: введённые символы через пробел (диктор читает по буквам).
String codeFieldSpokenValue(String text) => codeCellChars(text).join(' ');

/// Ячейки с невидимым полем под ними. Перестраивается только этот виджет (и только ячейки на каждый символ).
class CodeCellsField extends StatefulWidget {
  const CodeCellsField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.hasError,
    required this.cellHeight,
    required this.onChanged,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode focusNode;

  /// Поле принимает ввод (на время запроса выключено).
  final bool enabled;

  /// Рамки всех ячеек коралловые.
  final bool hasError;
  final double cellHeight;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;

  @override
  State<CodeCellsField> createState() => _CodeCellsFieldState();
}

class _CodeCellsFieldState extends State<CodeCellsField>
    with SingleTickerProviderStateMixin {
  late final AnimationController _blink = AnimationController(
    vsync: this,
    duration: codeCursorHalfPeriod,
    value: 1,
  );
  final ContextMenuController _menu = ContextMenuController();
  bool _animate = false;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_syncBlink);
  }

  @override
  void didUpdateWidget(CodeCellsField old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      old.focusNode.removeListener(_syncBlink);
      widget.focusNode.addListener(_syncBlink);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate =
        moneyLoaderAnimationsEnabled &&
        !MediaQuery.disableAnimationsOf(context);
    _syncBlink();
  }

  /// Курсор мигает, только пока поле в фокусе и анимации разрешены; иначе он статичный (виден).
  void _syncBlink() {
    final run = _animate && widget.focusNode.hasFocus;
    if (run && !_blink.isAnimating) {
      _blink.repeat(reverse: true);
    } else if (!run && _blink.isAnimating) {
      _blink.stop();
      _blink.value = 1;
    } else if (!run) {
      _blink.value = 1;
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_syncBlink);
    _menu.remove();
    _blink.dispose();
    super.dispose();
  }

  /// Нажатие на ячейки: фокус в поле (клавиатура открывается), курсор в конце.
  void _focus() {
    if (!widget.enabled) return;
    _menu.remove();
    if (widget.focusNode.hasFocus) {
      // фокус уже здесь, но клавиатуру могли убрать: показываем её снова
      unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.show'));
    } else {
      widget.focusNode.requestFocus();
    }
    _cursorToEnd();
  }

  void _cursorToEnd() {
    final c = widget.controller;
    c.selection = TextSelection.collapsed(offset: c.text.length);
  }

  /// Подставляет [text] (вставка или голосовой ввод): тем же форматтером, что и набор; замещает набранное.
  void _apply(String text) {
    final formatter = ActivationCodeFormatter();
    final value = formatter.formatEditUpdate(
      widget.controller.value,
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
    );
    widget.controller.value = value;
    widget.onChanged(value.text);
  }

  void _showPasteMenu(Offset globalPosition) {
    if (!widget.enabled) return;
    _focus();
    _menu.show(
      context: context,
      contextMenuBuilder: (menuContext) =>
          AdaptiveTextSelectionToolbar.buttonItems(
            anchors: TextSelectionToolbarAnchors(
              primaryAnchor: globalPosition,
              secondaryAnchor: globalPosition + const Offset(0, 56),
            ),
            buttonItems: [
              ContextMenuButtonItem(
                type: ContextMenuButtonType.paste,
                label: 'Вставить',
                onPressed: () async {
                  _menu.remove();
                  final data = await Clipboard.getData(Clipboard.kTextPlain);
                  if (!mounted) return;
                  final pasted = data?.text;
                  if (pasted != null && pasted.isNotEmpty) _apply(pasted);
                },
              ),
            ],
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context)
        .clamp(maxScaleFactor: codeCellMaxTextScale);
    return SizedBox(
      height: widget.cellHeight,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Ячейки: только рисуют набранное, в семантике их нет.
          ExcludeSemantics(
            child: IgnorePointer(
              child: _Cells(
                controller: widget.controller,
                focusNode: widget.focusNode,
                enabled: widget.enabled,
                hasError: widget.hasError,
                animate: _animate,
                cursor: _blink,
                scaler: scaler,
                height: widget.cellHeight,
              ),
            ),
          ),
          // Настоящее поле под ячейками: невидимое, но принимает ввод и отдаёт семантику.
          _InvisibleField(
            controller: widget.controller,
            focusNode: widget.focusNode,
            enabled: widget.enabled,
            onChanged: widget.onChanged,
            onSubmitted: widget.onSubmitted,
            onTap: _focus,
            onSetText: _apply,
          ),
          // Нажатия: любая ячейка фокусирует поле, долгое нажатие даёт «Вставить».
          // В семантике нажатий нет: их читает и выполняет узел настоящего поля (`onTap`), второго безымянного узла быть не должно.
          Positioned.fill(
            child: ExcludeSemantics(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _focus,
                onLongPressStart: (d) => _showPasteMenu(d.globalPosition),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Невидимое поле: текст, курсор и выделение прозрачные, рамки и фона нет, масштаб текста не зависит от настройки (иначе длинный
/// код прокручивался бы внутри поля). Семантика у него своя (метка, значение по символам, подсказка), её собирает [Semantics] выше.
class _InvisibleField extends StatelessWidget {
  const _InvisibleField({
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.onChanged,
    required this.onSubmitted,
    required this.onTap,
    required this.onSetText,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onTap;
  final ValueChanged<String> onSetText;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([controller, focusNode]),
      builder: (context, field) => Semantics(
        container: true,
        excludeSemantics: true,
        textField: true,
        enabled: enabled,
        focused: focusNode.hasFocus,
        label: codeFieldLabel,
        value: codeFieldSpokenValue(controller.text),
        hint: codeFieldSemanticsHint,
        onTap: onTap,
        onSetText: onSetText,
        child: field,
      ),
      // Само поле собирается один раз: на каждый символ перестраивается только обёртка семантики.
      child: IgnorePointer(
        child: MediaQuery.withNoTextScaling(
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            enabled: enabled,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            keyboardAppearance: Brightness.dark,
            textCapitalization: TextCapitalization.characters,
            enableInteractiveSelection: false,
            showCursor: false,
            cursorColor: BrandColors.transparent,
            style: const TextStyle(
              color: BrandColors.transparent,
              fontSize: 12,
              height: 1,
            ),
            inputFormatters: [ActivationCodeFormatter()],
            // filled: false обязательно: тема приложения заливает поля, и невидимое поле закрасило бы верх ячеек
            decoration: const InputDecoration(
              filled: false,
              isCollapsed: true,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
            onChanged: onChanged,
            onSubmitted: onSubmitted,
          ),
        ),
      ),
    );
  }
}

/// Ряд из 12 ячеек. Слушает контроллер и фокус: на каждый символ и смену фокуса пересобираются только ячейки.
class _Cells extends StatelessWidget {
  const _Cells({
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.hasError,
    required this.animate,
    required this.cursor,
    required this.scaler,
    required this.height,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final bool hasError;
  final bool animate;
  final Animation<double> cursor;
  final TextScaler scaler;
  final double height;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = codeCellWidth(constraints.maxWidth);
        return AnimatedBuilder(
          animation: Listenable.merge([controller, focusNode]),
          builder: (context, _) {
            final chars = codeCellChars(controller.text);
            // активная ячейка — следующая за набранными, и только пока поле в фокусе и код не набран целиком
            final active =
                enabled &&
                    focusNode.hasFocus &&
                    chars.length < activationCodeLength
                ? chars.length
                : -1;
            return Row(
              children: [
                for (var g = 0; g < 3; g++) ...[
                  if (g > 0) const SizedBox(width: codeGroupGap),
                  for (var i = 0; i < 4; i++) ...[
                    if (i > 0) const SizedBox(width: codeCellGap),
                    CodeCell(
                      key: ValueKey('code-cell-${g * 4 + i}'),
                      char: g * 4 + i < chars.length ? chars[g * 4 + i] : null,
                      active: g * 4 + i == active,
                      hasError: hasError,
                      animate: animate,
                      cursor: cursor,
                      scaler: scaler,
                      width: width,
                      height: height,
                    ),
                  ],
                ],
              ],
            );
          },
        );
      },
    );
  }
}

/// Одна ячейка: пустая (белая заливка 10%, рамка 50%), заполненная (белая, символ), активная (жёлтая рамка, свечение, курсор).
class CodeCell extends StatelessWidget {
  const CodeCell({
    super.key,
    required this.char,
    required this.active,
    required this.hasError,
    required this.animate,
    required this.cursor,
    required this.scaler,
    required this.width,
    required this.height,
  });

  /// Символ или `null`, если ячейка пуста.
  final String? char;
  final bool active;
  final bool hasError;

  /// Появление символа выключено при «Уменьшить движение» и в тестах.
  final bool animate;
  final Animation<double> cursor;
  final TextScaler scaler;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final filled = char != null;
    final borderColor = hasError
        ? BrandColors.loginError
        : active
        ? BrandColors.yellow
        : filled
        ? BrandColors.white
        : BrandColors.loginCellBorder;
    final box = Container(
      width: width,
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: filled ? BrandColors.white : BrandColors.loginCellFill,
        borderRadius: BorderRadius.circular(codeCellRadius),
        border: Border.all(
          color: borderColor,
          width: active ? codeCellActiveBorder : codeCellBorder,
        ),
        boxShadow: active
            ? [
                BoxShadow(
                  color: BrandColors.yellow.withValues(alpha: 0.35),
                  blurRadius: 8,
                ),
              ]
            : null,
      ),
      child: filled
          ? FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                char!,
                textScaler: scaler,
                style: const TextStyle(
                  color: BrandColors.loginCellText,
                  fontSize: codeCellFontSize,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                ),
              ),
            )
          : active
          ? FadeTransition(
              opacity: cursor,
              child: Container(
                width: 2,
                height: height * 0.45,
                decoration: BoxDecoration(
                  color: BrandColors.white,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            )
          : null,
    );
    if (!filled) return box;
    // появление символа: масштаб 0,9 → 1 за 90 мс (без анимации: сразу 1)
    return TweenAnimationBuilder<double>(
      key: ValueKey(char),
      tween: Tween(begin: animate ? codeCellAppearFrom : 1, end: 1),
      duration: animate ? codeCellAppear : Duration.zero,
      builder: (context, scale, child) =>
          Transform.scale(scale: scale, child: child),
      child: box,
    );
  }
}
