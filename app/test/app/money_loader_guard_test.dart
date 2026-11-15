import 'dart:io';

import 'package:app/app/money_loader.dart';
import 'package:flutter_test/flutter_test.dart';

// Охрана индикатора загрузки по исходникам: кольца в приложении заменены на MoneyLoader, анимация выключена во всех тестах одной
// настройкой (иначе вечный цикл повесит pumpAndSettle), и включает её только тест самого индикатора.

const String _ring =
    r'CircularProgressIndicator|LinearProgressIndicator|CupertinoActivityIndicator';

List<File> _dart(String dir) =>
    Directory(dir)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();

String _code(String text) => text
    .split('\n')
    .map(
      (l) => l.trimLeft().startsWith('//')
          ? ''
          : l.replaceFirst(RegExp(r'\s//.*$'), ''),
    )
    .join('\n');

void main() {
  test('положительный контроль: охрана видит кольца', () {
    expect(
      RegExp(_ring).hasMatch('child: CircularProgressIndicator()'),
      isTrue,
    );
    expect(
      RegExp(_ring)
          .hasMatch(_code('// CircularProgressIndicator\nfinal a = 1;')),
      isFalse,
    );
  });

  test('в lib нет колец загрузки: везде MoneyLoader (RefreshIndicator — потянуть для обновления — остаётся)', () {
    for (final f in _dart('lib')) {
      expect(
        RegExp(_ring).hasMatch(_code(f.readAsStringSync())),
        isFalse,
        reason: f.path,
      );
    }
    final withLoader = [
      for (final f in _dart('lib'))
        if (f.path != 'lib/app/money_loader.dart' &&
            f.readAsStringSync().contains('MoneyLoader('))
          f.path,
    ];
    expect(
      withLoader,
      containsAll([
        'lib/features/auth/ui/code_screen.dart',
        'lib/features/auth/ui/splash_screen.dart',
        'lib/features/auth/ui/lock_screen.dart',
        'lib/features/subscription/ui/expired_screen.dart',
      ]),
    );
    final refresh = _dart('lib')
        .where((f) => f.readAsStringSync().contains('RefreshIndicator('))
        .length;
    expect(
      refresh,
      greaterThanOrEqualTo(3),
      reason: 'потянуть для обновления не трогали',
    );
  });

  test('в тестах и сквозных тестах ждут MoneyLoader, а не кольцо', () {
    for (final dir in ['test', 'integration_test']) {
      for (final f in _dart(dir)) {
        if (f.path.endsWith('money_loader_guard_test.dart')) continue;
        expect(
          RegExp(_ring).hasMatch(_code(f.readAsStringSync())),
          isFalse,
          reason: f.path,
        );
      }
    }
  });

  test('анимация по умолчанию включена, а во всех тестах выключена одной настройкой', () {
    expect(
      File('lib/app/money_loader.dart').readAsStringSync(),
      contains('bool moneyLoaderAnimationsEnabled = true;'),
    );
    expect(
      File('test/flutter_test_config.dart').readAsStringSync(),
      contains('moneyLoaderAnimationsEnabled = false;'),
    );
    expect(
      moneyLoaderAnimationsEnabled,
      isFalse,
      reason: 'в этом процессе тестов',
    );
  });

  test('сквозные тесты выключают анимацию в e2eLayer до первого действия', () {
    final text = File('integration_test/support/e2e_support.dart')
        .readAsStringSync();
    final layer = text.substring(text.indexOf('Future<void> e2eLayer('));
    final off = layer.indexOf('moneyLoaderAnimationsEnabled = false;');
    expect(off, greaterThan(0));
    expect(off, lessThan(layer.indexOf('E2e(tester, binding')));
  });

  test(
    'включает анимацию только тест самого индикатора, и возвращает настройку',
    () {
      for (final f in _dart('test')) {
        final text = _code(f.readAsStringSync());
        if (f.path.endsWith('money_loader_test.dart') ||
            f.path.endsWith('money_loader_guard_test.dart') ||
            f.path.endsWith('loader_preview_guard_test.dart')) {
          continue;
        }
        expect(
          text.contains('moneyLoaderAnimationsEnabled = true'),
          isFalse,
          reason: f.path,
        );
      }
      final own = File('test/app/money_loader_test.dart').readAsStringSync();
      expect(own, contains('moneyLoaderAnimationsEnabled = true;'));
      expect(
        own,
        contains('addTearDown(() => moneyLoaderAnimationsEnabled = before)'),
      );
    },
  );
}
