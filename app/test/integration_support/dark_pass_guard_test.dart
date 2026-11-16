import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Слой 5 идёт и в тёмной теме симулятора (`run_all.sh`, appearance dark). Сквозные тесты на симуляторе не запускаются здесь, поэтому
// их тема-зависимые места защищены статически: ожидания по цветам берутся из палитры текущей темы (`paletteOf`,
// `AppPalette.of(brightness)`, `ChartPalette.of(brightness)`), а не из светлых констант; снимки тёмного прохода имеют суффикс
// `_dark` и не затирают светлые.

/// Обращение к светлой палитре (`AppColors.x`, `ChartColors.x`), а не любое слово с таким началом.
final RegExp _light = RegExp(r'\b(AppColors|ChartColors)\.');

String _read(String path) => File(path).readAsStringSync();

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
    'в сквозных тестах нет светлых констант палитры: AppColors и ChartColors',
    () {
      final files = _dart('integration_test');
      expect(files, isNotEmpty);
      for (final f in files) {
        final code = _code(f.readAsStringSync());
        expect(_light.hasMatch(code), isFalse, reason: f.path);
      }
    },
  );

  test(
    'положительный контроль: охрана видит светлую константу, но не имя функции',
    () {
      expect(_light.hasMatch(_code('final c = AppColors.card;')), isTrue);
      expect(_light.hasMatch(_code('final c = ChartColors.line;')), isTrue);
      expect(_light.hasMatch(_code('// AppColors.card')), isFalse);
      expect(
        _light.hasMatch(_code('void auditChartColors(String s) {}')),
        isFalse,
      );
    },
  );

  test('снимок тёмного прохода получает суффикс _dark', () {
    final code = _code(_read('integration_test/support/e2e_support.dart'));
    expect(code, contains("isDark ? '\${name}_dark' : name"));
    expect(code, contains('takeScreenshot(shotName)'));
    expect(code, contains('assertNotBlank(shotName, png)'));
  });

  test('цвета графиков в слое 5 считаются по яркости текущей темы', () {
    final code = _code(_read('integration_test/support/chart_checks.dart'));
    expect(
      code,
      contains(
        'chartColorProblems({Brightness brightness = Brightness.light})',
      ),
    );
    expect(code, contains('ChartPalette.of(brightness)'));
    expect(code, contains('AppPalette.of(brightness).card'));
    expect(
      code,
      contains('ChartPalette.of(Theme.of(context).brightness).axisText'),
    );
    final a11y = _code(_read('integration_test/a11y_test.dart'));
    expect(a11y, contains('chartColorProblems('));
    expect(a11y, contains('brightness: Theme.of('));
  });

  test('ожидания по цвету вкладки в слое 1 берутся из палитры темы', () {
    final code = _code(_read('integration_test/app_flow_test.dart'));
    expect(code, contains('paletteOf(tester).accent'));
    expect(_light.hasMatch(code), isFalse);
    expect(
      _code(_read('integration_test/support/e2e_support.dart')),
      contains('AppPalette paletteOf(WidgetTester tester)'),
    );
  });
}
