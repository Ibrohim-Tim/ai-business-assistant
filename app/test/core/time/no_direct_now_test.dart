import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Охрана часов: в lib/ системное время читается в одном месте (lib/core/time/app_clock.dart). Всё остальное получает время из
// часов приложения, поэтому тесты задают «сегодня» сами. Ловится и вызов, и передача без скобок (DateTime.now как значение).

final RegExp _now = RegExp(r'\bDateTime\.now\b');
const String _clockFile = 'lib/core/time/app_clock.dart';

/// Строки кода без комментариев (целиком закомментированные и хвостовые `// …`).
String _code(String text) => text
    .split('\n')
    .map(
      (l) => l.trimLeft().startsWith('//')
          ? ''
          : l.replaceFirst(RegExp(r'\s//.*$'), ''),
    )
    .join('\n');

List<File> _dart(String dir) =>
    Directory(dir)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();

void main() {
  test(
    'положительный контроль: охрана видит и вызов, и передачу без скобок',
    () {
      expect(_now.hasMatch('final t = DateTime.now();'), isTrue);
      expect(_now.hasMatch('clock ?? DateTime.now,'), isTrue);
      expect(_now.hasMatch(_code('// DateTime.now()\nfinal a = 1;')), isFalse);
      expect(_now.hasMatch(_code('final a = 1; // DateTime.now()')), isFalse);
      expect(_now.hasMatch('final t = MyDateTime.nowhere;'), isFalse);
    },
  );

  test('положительный контроль: в файле часов системное время читается', () {
    expect(_now.hasMatch(_code(File(_clockFile).readAsStringSync())), isTrue);
  });

  test('в lib/ вне файла часов нет DateTime.now (ни вызова, ни передачи)', () {
    final files = _dart('lib');
    expect(files, isNotEmpty);
    for (final f in files) {
      if (f.path == _clockFile) continue;
      expect(
        _now.hasMatch(_code(f.readAsStringSync())),
        isFalse,
        reason:
            '${f.path}: время берётся из AppClock или systemNow, не напрямую',
      );
    }
  });
}
