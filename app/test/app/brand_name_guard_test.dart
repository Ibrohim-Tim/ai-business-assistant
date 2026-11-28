import 'dart:io';

import 'package:app/app/brand.dart';
import 'package:flutter_test/flutter_test.dart';

// Название продукта живёт в одном месте: `lib/app/brand.dart` (`appName`, `appNameSpoken`). В коде (lib, test, integration_test,
// test_driver, tool) нет ни нового названия, ни прежнего «Ассистент» строкой; платформенные файлы (iOS Info.plist, Info-Debug.plist,
// Android манифест) и документы имя хранят текстом, и тест сверяет их с константой. Идентификаторы с этим словом (`NiysaWordmark`,
// `niysaWordmarkWidth`) и слово «ассистента» про сам продукт («ответ ассистента») названием не считаются.

/// Название как отдельное слово: слева и справа не буква, не цифра и не подчёркивание (у кириллицы `\b` не работает).
final RegExp _name = RegExp(
  r'(?<![\p{L}\p{N}_])('
  // части склеены, чтобы сам тест не содержал искомых слов
  'Ni'
  'ysa|Ни'
  'йса|Ас'
  'систент'
  r')(?![\p{L}\p{N}_])',
  unicode: true,
);

const List<String> _codeDirs = [
  'lib',
  'test',
  'integration_test',
  'test_driver',
  'tool',
];
const String _brandFile = 'lib/app/brand.dart';
const String _thisFile = 'test/app/brand_name_guard_test.dart';

/// Код без комментариев: целиком закомментированные строки и хвостовые `// …`.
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

String _read(String path) => File(path).readAsStringSync();

void main() {
  group('положительные контроли: охрана видит название', () {
    test('новое, прежнее и русское написание', () {
      final newName =
              'Ni'
              'ysa',
          ruName =
              'Ни'
              'йса',
          oldName =
              'Ас'
              'систент';
      expect(_name.hasMatch(_code("const t = '$newName';")), isTrue);
      expect(_name.hasMatch(_code('title: "$oldName",')), isTrue);
      expect(_name.hasMatch(_code("Text('$ruName: вход')")), isTrue);
    });

    test('идентификаторы, слова с продолжением и комментарии не считаются', () {
      for (final ok in [
        'const w = NiysaWordmark(width: 3);',
        'final k = niysaWordmarkWidth;',
        "Text('ответ ассистента')",
        "Text('ассистент')",
        '// ${'Ni'
            'ysa'} в комментарии',
        "final a = 1; // ${'Ас'
            'систент'}",
      ]) {
        expect(_name.hasMatch(_code(ok)), isFalse, reason: ok);
      }
    });
  });

  test('в коде приложения и тестов название строкой не зашито', () {
    var checked = 0;
    for (final dir in _codeDirs) {
      for (final f in _dart(dir)) {
        if (f.path == _brandFile || f.path == _thisFile) continue;
        checked++;
        expect(
          _name.hasMatch(_code(f.readAsStringSync())),
          isFalse,
          reason: '${f.path}: название берётся из appName / appNameSpoken',
        );
      }
    }
    expect(checked, greaterThan(100));
  });

  test('brand.dart задаёт обе константы, и это не совпадающие строки', () {
    final code = _code(_read(_brandFile));
    expect(code, contains("const String appName = '$appName';"));
    expect(code, contains("const String appNameSpoken = '$appNameSpoken';"));
    expect(
      appName,
      'Ni'
      'ysa',
    );
    expect(
      appNameSpoken,
      'Ни'
      'йса',
    );
    expect(appName, isNot(appNameSpoken));
  });

  test('приложение и экран ошибки конфигурации берут title из appName', () {
    for (final path in [
      'lib/app/app.dart',
      'lib/app/config_error_screen.dart',
    ]) {
      expect(_code(_read(path)), contains('title: appName,'), reason: path);
    }
  });

  group('платформенные файлы совпадают с константой', () {
    for (final path in [
      'ios/Runner/Info.plist',
      'ios/Runner/Info-Debug.plist',
    ]) {
      test('$path: CFBundleDisplayName и CFBundleName', () {
        final text = _read(path);
        for (final key in ['CFBundleDisplayName', 'CFBundleName']) {
          final m = RegExp('<key>$key</key>\\s*<string>([^<]*)</string>')
              .firstMatch(text);
          expect(m, isNotNull, reason: key);
          expect(m!.group(1), appName, reason: '$path $key');
        }
      });
    }

    test('Android: android:label приложения', () {
      final m = RegExp(
        r'<application[^>]*?android:label="([^"]*)"',
        dotAll: true,
      ).firstMatch(_read('android/app/src/main/AndroidManifest.xml'));
      expect(m, isNotNull);
      expect(m!.group(1), appName);
    });

    test('положительный контроль: разбор различает чужое имя', () {
      final m = RegExp('<key>CFBundleName</key>\\s*<string>([^<]*)</string>')
          .firstMatch('<key>CFBundleName</key>\n\t<string>app</string>');
      expect(m!.group(1), isNot(appName));
    });
  });

  test('README приложения называет его по константе', () {
    expect(_read('README.md').split('\n').first, startsWith('# $appName'));
  });
}
