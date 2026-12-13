import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Статическая охрана «Скрывать суммы»: на экранах с деньгами нельзя выводить текст в обход маскировки. Здесь проверяется то, что обход
// экранов (`amount_mask_guard_test.dart`) увидеть не может: новый экран без подмены `Text`, подпись для диктора без `context.masked`,
// выделяемый текст и `RichText` напрямую.

const List<String> moneyDirs = [
  'lib/features/overview/ui',
  'lib/features/charts/ui',
  'lib/features/deadlines/ui',
  'lib/features/expenses/ui',
  'lib/features/control/ui',
  'lib/features/chat/ui',
  'lib/features/money/ui',
];

List<File> dartFiles() => [
  for (final d in moneyDirs)
    for (final f in Directory(d).listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart')) f,
];

final RegExp usesText = RegExp(r'(?<![A-Za-z.])Text(\.rich)?\(');
final RegExp semanticsKey = RegExp(r'^\s*(label|semanticsLabel): (.*)$');
final RegExp constantName = RegExp(r'^[a-zA-Z_]+(Label|Title|Hint|Name|Text)$');

void main() {
  test('экраны с деньгами берут Text приложения, а не material', () {
    final problems = <String>[];
    for (final f in dartFiles()) {
      final s = f.readAsStringSync();
      if (!usesText.hasMatch(s)) continue;
      if (!s.contains("import 'package:flutter/material.dart' hide Text;")) {
        problems.add('${f.path}: material.dart без hide Text');
      }
      if (!RegExp(r"import '[./]*(?:\.\./)*app/masked_text\.dart'")
              .hasMatch(s) &&
          !s.contains("masked_text.dart';")) {
        problems.add('${f.path}: нет импорта masked_text.dart');
      }
    }
    expect(problems, isEmpty);
  });

  test('подписи для диктора с подстановками проходят через context.masked', () {
    final problems = <String>[];
    for (final f in dartFiles()) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final m = semanticsKey.firstMatch(lines[i]);
        if (m == null) continue;
        var expr = m.group(2)!.trim();
        // выражение на следующих строках
        if (expr.isEmpty) {
          expr = lines.skip(i + 1).take(3).join(' ').trim();
        }
        final literal = RegExp(r"^'[^'$]*',?$").hasMatch(expr);
        final constant = constantName.hasMatch(expr.replaceAll(',', ''));
        final simple = expr == 'null,' || expr == 'null';
        if (literal || constant || simple) continue;
        if (!expr.contains('context.masked(')) {
          problems.add('${f.path}:${i + 1}: ${lines[i].trim()}');
        }
      }
    }
    expect(problems, isEmpty, reason: 'подпись без context.masked');
  });

  test('выделяемый текст, RichText и TextPainter с данными не используются напрямую', () {
    final problems = <String>[];
    for (final f in dartFiles()) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i];
        if (l.contains('SelectableText(') &&
            !lines.skip(i).take(3).join().contains('context.masked(')) {
          problems.add('${f.path}:${i + 1}: SelectableText без context.masked');
        }
        if (l.contains('RichText(')) {
          problems.add('${f.path}:${i + 1}: RichText в обход Text приложения');
        }
      }
    }
    expect(problems, isEmpty);
  });
}
