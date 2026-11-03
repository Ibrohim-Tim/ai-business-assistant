import 'dart:math' as math;

import 'package:flutter/services.dart';

/// Алфавит кода активации (совпадает с серверным `codeAlphabet`): без похожих знаков 0/O, 1/I.
const String activationCodeAlphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';

/// Длина кода без дефисов.
const int activationCodeLength = 12;

const int _groupLength = 4;

final RegExp _ignored = RegExp(r'[\s\p{Z}\p{Pd}\u2212\p{C}]', unicode: true);

/// Приводит введённое или вставленное к виду без разделителей: убирает пробелы, переводы строк, дефисы
/// (в том числе типографские, которые мессенджеры подставляют сами) и невидимые знаки; латинские `a–z`
/// становятся заглавными. Регистр меняется только у ASCII: «ſ» и «ı» не превращаются в `S` и `I`
/// (сервер такой код отвергает, и пользователь должен это видеть). Остальные знаки остаются как есть.
String normalizeActivationCode(String input) {
  final cleaned = input.replaceAll(_ignored, '');
  final out = StringBuffer();
  for (final rune in cleaned.runes) {
    out.writeCharCode(rune >= 0x61 && rune <= 0x7A ? rune - 0x20 : rune);
  }
  return out.toString();
}

/// Расставляет дефисы `XXXX-XXXX-XXXX` в нормализованном коде и обрезает до [activationCodeLength] знаков.
String formatActivationCode(String normalized) {
  final runes = normalized.runes.take(activationCodeLength).toList();
  final out = StringBuffer();
  for (var i = 0; i < runes.length; i++) {
    if (i > 0 && i % _groupLength == 0) out.write('-');
    out.writeCharCode(runes[i]);
  }
  return out.toString();
}

/// Нормализованный код состоит ровно из 12 знаков алфавита.
bool isValidActivationCode(String normalized) {
  final runes = normalized.runes.toList();
  if (runes.length != activationCodeLength) return false;
  return runes.every(
    (r) => r < 0x80 && activationCodeAlphabet.contains(String.fromCharCode(r)),
  );
}

/// Форматтер поля кода: ввод и вставка проходят одну и ту же нормализацию и разбивку на группы.
class ActivationCodeFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final formatted = formatActivationCode(
      normalizeActivationCode(newValue.text),
    );
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(
        offset: _cursorOffset(newValue, formatted),
      ),
    );
  }

  /// Курсор остаётся после того же знака, после которого стоял, с учётом вставленных дефисов.
  static int _cursorOffset(TextEditingValue value, String formatted) {
    final offset = value.selection.extentOffset;
    if (offset < 0 || offset > value.text.length) return formatted.length;
    final before = normalizeActivationCode(value.text.substring(0, offset));
    final count = math.min(before.runes.length, activationCodeLength);
    if (count == 0) return 0;
    final position = count + (count - 1) ~/ _groupLength;
    return math.min(position, formatted.length);
  }
}
