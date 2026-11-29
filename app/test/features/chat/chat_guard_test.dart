import 'dart:io';

import 'package:app/features/chat/bloc/chat_state.dart';
import 'package:app/features/chat/ui/chat_messages.dart';
import 'package:flutter_test/flutter_test.dart';

// Страж чата: в lib/ для чата нет записи на диск и нет журнала. История и черновик живут только в памяти Cubit и пропадают
// вместе с ним (блокировка, выход, 401, «Забыли код?»); текст вопросов и ответов нигде не пишется.

/// Что нельзя в коде чата: импорты хранилищ и файлов, журнал и печать, запись и чтение файлов.
final List<RegExp> forbidden = [
  RegExp(r"import\s+'dart:io'"),
  RegExp(r"import\s+'dart:developer'"),
  RegExp(
    r"import\s+'package:(shared_preferences|flutter_secure_storage|path_provider|sqflite|hive|hive_flutter|drift|isar|objectbox|logging|logger|sembast|get_storage)\b",
  ),
  RegExp(r"import\s+'[./]*(?:\.\./)*core/storage/"),
  RegExp(r'\bFile\s*\('),
  RegExp(r'\bDirectory\s*\('),
  RegExp(
    r'\.(writeAsString|writeAsBytes|writeAsStringSync|writeAsBytesSync|openWrite)\b',
  ),
  RegExp(r'\bSharedPreferences\b'),
  RegExp(r'\bFlutterSecureStorage\b'),
  RegExp(r'\bdebugPrint\s*\('),
  RegExp(r'(?<![A-Za-z_.])print\s*\('),
  RegExp(r'\bdeveloper\.log\s*\('),
  RegExp(r'\bcoverLog\b'),
  RegExp(r'\bLogger\s*\('),
];

List<String> violations(File file) {
  final found = <String>[];
  final lines = file.readAsLinesSync();
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trimLeft().startsWith('//')) continue;
    for (final re in forbidden) {
      if (re.hasMatch(line)) found.add('${file.path}:${i + 1}: ${re.pattern}');
    }
  }
  return found;
}

List<File> dartFiles(String dir) =>
    Directory(dir)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();

void main() {
  final chatFiles = dartFiles('lib/features/chat');

  test('файлы чата найдены (контроль самого стража)', () {
    final names = chatFiles.map((f) => f.uri.pathSegments.last).toSet();
    expect(
      names,
      containsAll([
        'chat_cubit.dart',
        'chat_state.dart',
        'chat_api.dart',
        'chat_models.dart',
        'chat_chips.dart',
        'chat_messages.dart',
        'chat_screen.dart',
      ]),
    );
  });

  test(
    'в lib/features/chat нет записи на диск, хранилищ, журнала и печати',
    () {
      final found = [for (final f in chatFiles) ...violations(f)];
      expect(found, isEmpty, reason: found.join('\n'));
    },
  );

  group(
    'положительный контроль: страж видит запрещённое там, где оно есть',
    () {
      test(
        'хранилище токена и кода: запись на диск и защищённое хранилище',
        () {
          final storage = dartFiles('lib/core/storage');
          final found = [for (final f in storage) ...violations(f)];
          expect(
            found,
            isNotEmpty,
            reason:
                'в lib/core/storage хранилища есть, страж обязан их находить',
          );
          expect(found.join('\n'), contains('flutter_secure_storage'));
        },
      );

      test('журнал крышки: debugPrint', () {
        final found = violations(File('lib/app/cover_log.dart'));
        expect(found.join('\n'), contains('debugPrint'));
      });

      test('придуманные нарушения находятся', () {
        final tmp = Directory.systemTemp.createTempSync('chat_guard');
        addTearDown(() => tmp.deleteSync(recursive: true));
        final bad = File('${tmp.path}/bad.dart')
          ..writeAsStringSync(
            "import 'dart:io';\n"
            "import 'package:shared_preferences/shared_preferences.dart';\n"
            "void f(String q) { print(q); debugPrint(q); File('x').writeAsStringSync(q); }\n",
          );
        final found = violations(bad).join('\n');
        for (final needle in [
          'dart:io',
          'shared_preferences',
          r'\bFile',
          'print',
          'writeAs',
        ]) {
          expect(found, contains(needle), reason: needle);
        }
      });
    },
  );

  test('хранилища входа о чате ничего не знают: стирать нечего, потому что не пишется', () {
    for (final f in dartFiles('lib/core/storage')) {
      expect(
        f.readAsStringSync().toLowerCase(),
        isNot(contains('chat')),
        reason: f.path,
      );
    }
  });

  test('запись на диск не упоминается и в самом состоянии чата', () {
    // состояние — просто данные в памяти: ни сериализации, ни toJson у реплик нет
    final source = File('lib/features/chat/bloc/chat_state.dart')
        .readAsStringSync();
    expect(source, isNot(contains('toJson')));
    expect(source, isNot(contains('fromJson')));
    expect(chatMaxMessages, 20);
    expect(chatFailureText(ChatFailure.network), isNotEmpty);
  });
}
