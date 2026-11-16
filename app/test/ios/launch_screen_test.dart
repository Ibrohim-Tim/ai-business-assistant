import 'dart:convert';
import 'dart:io';

import 'package:app/app/theme.dart';
import 'package:flutter_test/flutter_test.dart';

// Экран запуска iOS не мигает светлым в тёмной теме: фон LaunchScreen и фон окна Flutter до первого кадра (Main.storyboard) берутся
// из одного именованного цвета LaunchBackground (Assets.xcassets), у которого есть светлое и тёмное значения. Тёмное совпадает с
// фоном тёмной темы приложения (AppPalette.dark.background), светлое — фон светлой темы #F6F5F0. Интерфейс не принудительно светлый.

const String _colorset =
    'ios/Runner/Assets.xcassets/LaunchBackground.colorset/Contents.json';
const String _launch = 'ios/Runner/Base.lproj/LaunchScreen.storyboard';
const String _main = 'ios/Runner/Base.lproj/Main.storyboard';
const String _plist = 'ios/Runner/Info.plist';
const String _plistDebug = 'ios/Runner/Info-Debug.plist';

/// Значение компонента цвета каталога ресурсов: `0xFF` (шестнадцатеричное) или `1.000` (дробное).
double _component(Object? v) {
  final s = v! as String;
  if (s.startsWith('0x')) return int.parse(s.substring(2), radix: 16) / 255.0;
  return double.parse(s);
}

(double, double, double) _rgb(Map<String, dynamic> entry) {
  final c =
      (entry['color'] as Map<String, dynamic>)['components']
          as Map<String, dynamic>;
  return (_component(c['red']), _component(c['green']), _component(c['blue']));
}

void main() {
  late Map<String, dynamic> set;
  late List<Map<String, dynamic>> colors;

  setUpAll(() {
    set =
        json.decode(File(_colorset).readAsStringSync()) as Map<String, dynamic>;
    colors = (set['colors'] as List).cast<Map<String, dynamic>>();
  });

  Map<String, dynamic> byAppearance(String? value) => colors.singleWhere((c) {
    final a = c['appearances'] as List?;
    return value == null
        ? a == null
        : a != null &&
              a.length == 1 &&
              (a.single as Map)['appearance'] == 'luminosity' &&
              (a.single as Map)['value'] == value;
  });

  group('именованный цвет LaunchBackground', () {
    test('два значения: без указания темы (светлое) и для тёмной', () {
      expect(colors, hasLength(2));
      expect(() => byAppearance(null), returnsNormally);
      expect(() => byAppearance('dark'), returnsNormally);
    });

    test('тёмное значение — фон тёмной темы приложения #091418', () {
      final (r, g, b) = _rgb(byAppearance('dark'));
      final p = AppPalette.dark.background;
      expect(r, closeTo(p.r, 1 / 255 / 2));
      expect(g, closeTo(p.g, 1 / 255 / 2));
      expect(b, closeTo(p.b, 1 / 255 / 2));
      expect(p.toARGB32(), 0xFF091418);
    });

    test(
      'светлое значение — фон светлой темы приложения #F6F5F0, не белый',
      () {
        final (r, g, b) = _rgb(byAppearance(null));
        final p = AppPalette.light.background;
        expect(r, closeTo(p.r, 1 / 255 / 2));
        expect(g, closeTo(p.g, 1 / 255 / 2));
        expect(b, closeTo(p.b, 1 / 255 / 2));
        expect(p.toARGB32(), 0xFFF6F5F0);
        expect((r, g, b), isNot((1.0, 1.0, 1.0)));
      },
    );

    test('цвет непрозрачный в обеих темах', () {
      for (final c in colors) {
        final comps = (c['color'] as Map)['components'] as Map;
        expect(_component(comps['alpha']), 1.0);
      }
    });
  });

  group('storyboard-файлы берут фон из этого цвета', () {
    for (final path in [_launch, _main]) {
      test(path, () {
        final xml = File(path).readAsStringSync();
        expect(
          xml,
          contains('<color key="backgroundColor" name="LaunchBackground"/>'),
          reason: 'фон вида задан именем цвета',
        );
        expect(
          xml,
          contains('<namedColor name="LaunchBackground">'),
          reason: 'цвет объявлен в ресурсах',
        );
        expect(xml, contains('<capability name="Named colors"'));
        // запасное значение цвета в самом storyboard (его Xcode берёт, пока каталог не собран) — фон светлой темы приложения #F6F5F0
        final m = RegExp(
          r'<namedColor name="LaunchBackground">\s*<color red="([\d.]+)" green="([\d.]+)" blue="([\d.]+)"',
        ).firstMatch(xml)!;
        final light = AppPalette.light.background;
        expect(double.parse(m.group(1)!), closeTo(light.r, 1 / 255 / 2));
        expect(double.parse(m.group(2)!), closeTo(light.g, 1 / 255 / 2));
        expect(double.parse(m.group(3)!), closeTo(light.b, 1 / 255 / 2));
        // белый фон вида, заданный числами, остаться не должен (он мигал бы в тёмной теме)
        expect(
          RegExp(r'<color key="backgroundColor"[^>]*(red="1"|white="1")')
              .hasMatch(xml),
          isFalse,
          reason: 'жёсткий белый фон вида',
        );
      });
    }
  });

  group('тёмный интерфейс не отключён', () {
    for (final path in [_plist, _plistDebug]) {
      test('$path без UIUserInterfaceStyle', () {
        expect(
          File(path).readAsStringSync(),
          isNot(contains('UIUserInterfaceStyle')),
        );
      });
    }
  });

  test('положительный контроль: разбор различает чужое значение цвета', () {
    final wrong = {
      'color': {
        'components': {'red': '0xFF', 'green': '0xFF', 'blue': '0xFF'},
      },
    };
    expect(_rgb(wrong), (1.0, 1.0, 1.0));
    expect(_component('0x0C'), closeTo(12 / 255, 1e-9));
    expect(_component('0.5'), 0.5);
  });
}
