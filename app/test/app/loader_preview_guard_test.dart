import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Точка входа предпросмотра индикатора (`tool/loader_preview.dart`) не часть приложения: её не импортирует ни один файл из lib/,
// сборка приложения (в том числе релизная) идёт с lib/main.dart, и ни в проекте iOS, ни в pubspec, ни в тестовых драйверах её нет.

const String _entry = 'loader_preview';

List<File> _files(String dir, {String? ext}) =>
    Directory(dir)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => ext == null || f.path.endsWith(ext))
        .toList();

void main() {
  test('точка входа существует и имеет собственный main', () {
    final text = File('tool/loader_preview.dart').readAsStringSync();
    expect(text, contains('void main()'));
    expect(text, contains('moneyLoaderAnimationsEnabled = true;'));
  });

  test('lib/ не ссылается на предпросмотр: ни импортом, ни строкой', () {
    for (final f in _files('lib', ext: '.dart')) {
      expect(f.readAsStringSync().contains(_entry), isFalse, reason: f.path);
    }
  });

  test(
    'приложение собирается с lib/main.dart, а предпросмотр не лежит в lib/',
    () {
      expect(File('lib/main.dart').existsSync(), isTrue);
      expect(File('lib/main.dart').readAsStringSync(), contains('void main('));
      expect(
        Directory('lib')
            .listSync(recursive: true)
            .where((e) => e.path.contains(_entry)),
        isEmpty,
      );
    },
  );

  test('предпросмотр не упомянут в pubspec, проекте iOS, тестовых драйверах и сквозных тестах', () {
    final paths = <File>[
      File('pubspec.yaml'),
      ..._files('ios').where((f) {
        final p = f.path;
        // Generated.xcconfig, ephemeral/ и flutter_export_environment.sh пишет сам `flutter run` (там цель последнего запуска,
        // например предпросмотра): они в .gitignore и не часть проекта, проверяются только файлы проекта
        if (p.endsWith('Generated.xcconfig') ||
            p.contains('/ephemeral/') ||
            p.endsWith('flutter_export_environment.sh')) {
          return false;
        }
        return p.endsWith('.pbxproj') ||
            p.endsWith('.plist') ||
            p.endsWith('.xcscheme') ||
            p.endsWith('.xcconfig');
      }),
      ..._files('test_driver'),
      ..._files('integration_test', ext: '.dart'),
    ];
    for (final f in paths) {
      expect(f.readAsStringSync().contains(_entry), isFalse, reason: f.path);
    }
  });

  test('предпросмотр запускается только скриптом run_on_phone.sh в режиме --loader-preview, в debug (или в profile по флагу --profile), release никогда', () {
    final script = File('integration_test/run_on_phone.sh').readAsStringSync();
    final lines = script
        .split('\n')
        .where(
          (l) =>
              l.contains('-t tool/loader_preview.dart') &&
              !l.trimLeft().startsWith('#'),
        );
    expect(lines, isNotEmpty);
    for (final l in lines) {
      if (l.contains('flutter run -d')) {
        // режим берётся из RUN_MODE: debug по умолчанию, profile по флагу --profile; release скрипт не собирает
        expect(l, contains('"--\$RUN_MODE"'));
        expect(l, isNot(contains('--release')));
      }
    }
    expect(script, contains('RUN_MODE=debug'));
    expect(script, isNot(contains('build ipa')));
    expect(script, isNot(contains('--release')));
    for (final f in _files('integration_test', ext: '.sh')) {
      if (f.path.endsWith('run_on_phone.sh')) continue;
      expect(f.readAsStringSync().contains(_entry), isFalse, reason: f.path);
    }
  });
}
