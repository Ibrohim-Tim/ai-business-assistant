import 'dart:io';

import 'package:app/app/theme.dart';
import 'package:flutter_test/flutter_test.dart';

// Бренд в платформенных ресурсах: бирюзовый фон адаптивной иконки и заставки Android совпадает с BrandColors.teal, адаптивная
// иконка собрана из слоёв, заставка одинакова в светлой и тёмной теме (включая системную заставку Android 12+). Android не
// собирается на этой машине (нет SDK): файлы проверяются разбором текста, не сборкой.

const String _res = 'android/app/src/main/res';

String _read(String path) => File('$_res/$path').readAsStringSync();

String _hex(int argb) =>
    '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

void main() {
  test('values/colors.xml: brand_teal совпадает с BrandColors.teal', () {
    final m = RegExp(r'<color name="brand_teal">(#[0-9A-Fa-f]{6})</color>')
        .firstMatch(_read('values/colors.xml'));
    expect(m, isNotNull);
    expect(m!.group(1)!.toUpperCase(), _hex(BrandColors.teal.toARGB32()));
  });

  test('адаптивная иконка: фон бирюзовый, слой и одноцветный слой', () {
    final xml = _read('mipmap-anydpi-v26/ic_launcher.xml');
    expect(xml, contains('<adaptive-icon'));
    expect(xml, contains('<background android:drawable="@color/brand_teal"'));
    expect(
      xml,
      contains('<foreground android:drawable="@mipmap/ic_launcher_foreground"'),
    );
    expect(
      xml,
      contains('<monochrome android:drawable="@mipmap/ic_launcher_monochrome"'),
    );
  });

  test(
    'заставка: бирюзовый фон и значок по центру, один файл на все версии',
    () {
      final xml = _read('drawable/launch_background.xml');
      expect(xml, contains('<item android:drawable="@color/brand_teal"'));
      expect(xml, contains('android:gravity="center"'));
      expect(xml, contains('android:src="@mipmap/ic_launcher_foreground"'));
      expect(
        Directory('$_res/drawable-v21').existsSync(),
        isFalse,
        reason: 'drawable-v21 перекрывал бы этот файл прежним (белым)',
      );
      expect(xml, isNot(contains('android:color/white')));
    },
  );

  group('LaunchTheme: заставка одна при светлой и тёмной теме телефона', () {
    for (final dir in [
      'values',
      'values-night',
      'values-v31',
      'values-night-v31',
    ]) {
      test('$dir/styles.xml', () {
        final xml = _read('$dir/styles.xml');
        final theme = RegExp(
          r'<style name="LaunchTheme"[^>]*>(.*?)</style>',
          dotAll: true,
        ).firstMatch(xml);
        expect(theme, isNotNull);
        expect(
          theme!.group(1),
          contains(
            'name="android:windowBackground">@drawable/launch_background<',
          ),
        );
        if (dir.endsWith('v31')) {
          // Android 12+: системная заставка игнорирует windowBackground.
          expect(
            theme.group(1),
            contains(
              'name="android:windowSplashScreenBackground">@color/brand_teal<',
            ),
          );
          expect(
            theme.group(1),
            contains(
              'name="android:windowSplashScreenAnimatedIcon">@mipmap/ic_launcher_foreground<',
            ),
          );
        }
      });
    }

    test('светлая и тёмная версии различаются только родителем', () {
      String body(String d) => RegExp(
        r'<style name="LaunchTheme"[^>]*>(.*?)</style>',
        dotAll: true,
      ).firstMatch(_read('$d/styles.xml'))!.group(1)!;
      expect(body('values'), body('values-night'));
      expect(body('values-v31'), body('values-night-v31'));
    });
  });

  test('все XML ресурсов Android — хорошо оформленные документы', () {
    final files = Directory(_res)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.xml'))
        .toList();
    expect(files.length, greaterThanOrEqualTo(8));
    for (final f in files) {
      final t = f.readAsStringSync();
      expect(t.trimLeft(), startsWith('<?xml'), reason: f.path);
      // теги открываются и закрываются парно (без разбора атрибутов)
      final stack = <String>[];
      for (final m in RegExp(r'<(/?)([A-Za-z][\w:.-]*)[^>]*?(/?)>').allMatches(
        t
            .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
            .replaceAll(RegExp(r'<\?.*?\?>', dotAll: true), ''),
      )) {
        final closing = m.group(1) == '/', selfClosed = m.group(3) == '/';
        if (selfClosed) continue;
        if (closing) {
          expect(stack, isNotEmpty, reason: f.path);
          expect(stack.removeLast(), m.group(2), reason: f.path);
        } else {
          stack.add(m.group(2)!);
        }
      }
      expect(stack, isEmpty, reason: f.path);
    }
  });

  test('SVG бренда без служебной метки c2pa и без метаданных', () {
    final files = Directory('design/brand')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.svg'))
        .toList();
    expect(files, hasLength(3));
    for (final f in files) {
      final t = f.readAsStringSync();
      expect(t, isNot(contains('c2pa')), reason: f.path);
      expect(t, isNot(contains('<metadata')), reason: f.path);
      // осталась картинка: корень svg с размерами и хотя бы один контур
      expect(t, startsWith('<svg '), reason: f.path);
      // v2: контуры начинаются с «N» (`M0.00 693.36`), заливка evenodd (просвет «a»), плашка — пилюля (`rx` = высота / 2)
      expect(t, contains('<path d="M0.00 693.36'), reason: f.path);
      expect(t, contains('fill-rule="evenodd"'), reason: f.path);
      expect(t, contains('rx="67.1875"'), reason: f.path);
    }
  });

  test('положительный контроль: охрана видит метку c2pa', () {
    expect(
      '<svg xmlns:c2pa="x"><metadata><c2pa:manifest>A</c2pa:manifest></metadata></svg>',
      contains('c2pa'),
    );
  });
}
