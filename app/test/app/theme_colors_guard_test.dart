import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Охрана цветов: в lib/ цвета берутся только из темы (`context.palette`, `context.chartColors`, `Theme.of(context).colorScheme`).
// Своих цветов в экранах нет: ни `Color(0x…)`, ни `Colors.*`, ни статичных светлых палитр `AppColors` и `ChartColors`, ни прямого
// выбора `AppPalette.light` или `AppPalette.dark`: такой цвет остался бы светлым в тёмной теме. Цвета заданы в двух файлах, они
// перечислены здесь по именам.

const Set<String> _allowedFiles = {
  'lib/app/theme.dart',
  'lib/features/charts/ui/chart_colors.dart',
};

final Map<String, RegExp> _forbidden = {
  'конструктор Color(...)': RegExp(r'\bColor\s*\('),
  'Color.fromARGB, Color.fromRGBO, Color.from': RegExp(r'\bColor\.from'),
  'шестнадцатеричный цвет 0xAARRGGBB': RegExp(r'\b0x[0-9a-fA-F]{8}\b'),
  'Colors.*': RegExp(r'\bColors\.'),
  'CupertinoColors.*': RegExp(r'\bCupertinoColors\.'),
  'AppColors (светлая палитра)': RegExp(r'\bAppColors\b'),
  'ChartColors (светлая палитра графиков)': RegExp(r'\bChartColors\b'),
  'AppPalette.light и AppPalette.dark напрямую': RegExp(
    r'\bAppPalette\.(light|dark)\b',
  ),
  'ChartPalette.light и ChartPalette.dark напрямую': RegExp(
    r'\bChartPalette\.(light|dark)\b',
  ),
};

/// Код без комментариев: целиком закомментированные строки и хвостовые `// …`.
String _code(String text) => text
    .split('\n')
    .map(
      (l) => l.trimLeft().startsWith('//')
          ? ''
          : l.replaceFirst(RegExp(r'\s//.*$'), ''),
    )
    .join('\n');

List<String> _violations(String code) => [
  for (final e in _forbidden.entries)
    if (e.value.hasMatch(code)) e.key,
];

List<File> _dart(String dir) =>
    Directory(dir)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));

void main() {
  group(
    'положительные контроли: охрана видит каждый запрещённый вид цвета',
    () {
      final samples = <String, String>{
        'конструктор Color(...)': 'final c = Color(0xFF112233);',
        'Color.fromARGB, Color.fromRGBO, Color.from':
            'final c = Color.fromARGB(255, 1, 2, 3);',
        'шестнадцатеричный цвет 0xAARRGGBB': 'final x = 0xFF123456;',
        'Colors.*': 'final c = Colors.white;',
        'CupertinoColors.*': 'final c = CupertinoColors.black;',
        'AppColors (светлая палитра)': 'final c = AppColors.card;',
        'ChartColors (светлая палитра графиков)': 'final c = ChartColors.line;',
        'AppPalette.light и AppPalette.dark напрямую':
            'final p = AppPalette.dark;',
        'ChartPalette.light и ChartPalette.dark напрямую':
            'final p = ChartPalette.light;',
      };

      samples.forEach((name, code) {
        test(name, () {
          expect(_violations(_code(code)), contains(name));
        });
      });

      test('все запрещённые виды покрыты примерами', () {
        expect(samples.keys.toSet(), _forbidden.keys.toSet());
      });

      test('комментарии, типы и обращения к теме нарушением не считаются', () {
        for (final ok in [
          '// final c = Colors.white;',
          'final a = 1; // Color(0xFF000000)',
          'final Color? c = null;',
          'final List<Color> cs = [];',
          'final c = context.palette.card;',
          'final c = context.chartColors.line;',
          'final c = Theme.of(context).colorScheme.surface;',
          'final p = AppPalette.of(brightness);',
          'final d = x.toColor();',
        ]) {
          expect(_violations(_code(ok)), isEmpty, reason: ok);
        }
      });
    },
  );

  group('файлы палитры', () {
    test(
      'перечисленные файлы существуют и сами задают цвета (список не устарел)',
      () {
        for (final path in _allowedFiles) {
          final file = File(path);
          expect(file.existsSync(), isTrue, reason: path);
          expect(
            _violations(_code(file.readAsStringSync())),
            isNotEmpty,
            reason: '$path больше не задаёт цвета: уберите его из списка',
          );
        }
      },
    );

    test('дарк-палитры заданы там, где им место', () {
      expect(
        File('lib/app/theme.dart').readAsStringSync(),
        contains('static const AppPalette dark'),
      );
      expect(
        File('lib/features/charts/ui/chart_colors.dart').readAsStringSync(),
        contains('static const ChartPalette dark'),
      );
    });
  });

  test('в lib/ вне файлов палитры цветов в коде нет: только из темы', () {
    final files = _dart('lib');
    expect(files.length, greaterThan(40));
    var checked = 0;
    for (final f in files) {
      if (_allowedFiles.contains(f.path)) continue;
      checked++;
      expect(
        _violations(_code(f.readAsStringSync())),
        isEmpty,
        reason:
            '${f.path}: цвет берётся из context.palette, context.chartColors '
            'или из ColorScheme темы, а не задаётся в коде',
      );
    }
    expect(checked, files.length - _allowedFiles.length);
  });
}
