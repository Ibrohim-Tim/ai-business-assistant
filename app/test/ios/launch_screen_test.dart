import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app/app/brand/niysa_paths.dart';
import 'package:app/app/theme.dart';
import 'package:flutter_test/flutter_test.dart';

// Экран запуска iOS бирюзовый бренда (BrandColors.teal, #12606F) в светлой и в тёмной теме телефона: фон LaunchScreen и фон окна
// Flutter до первого кадра (Main.storyboard) берутся из одного именованного цвета LaunchBackground (Assets.xcassets), у которого
// остались два значения (светлое и тёмное), оба бирюзовые. По центру надпись Niysa из набора LaunchImage (220 pt, 1x/2x/3x).
// Интерфейс не принудительно светлый: после заставки приложение идёт по теме телефона.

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

    test('светлое и тёмное значения — бирюзовый бренда #12606F', () {
      final teal = BrandColors.teal;
      expect(teal.toARGB32(), 0xFF12606F);
      for (final entry in [byAppearance(null), byAppearance('dark')]) {
        final (r, g, b) = _rgb(entry);
        expect(r, closeTo(teal.r, 1 / 255 / 2));
        expect(g, closeTo(teal.g, 1 / 255 / 2));
        expect(b, closeTo(teal.b, 1 / 255 / 2));
      }
    });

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
        // запасное значение цвета в самом storyboard (его Xcode берёт, пока каталог не собран) — тот же бирюзовый бренда
        final m = RegExp(
          r'<namedColor name="LaunchBackground">\s*<color red="([\d.]+)" green="([\d.]+)" blue="([\d.]+)"',
        ).firstMatch(xml)!;
        final teal = BrandColors.teal;
        expect(double.parse(m.group(1)!), closeTo(teal.r, 1 / 255 / 2));
        expect(double.parse(m.group(2)!), closeTo(teal.g, 1 / 255 / 2));
        expect(double.parse(m.group(3)!), closeTo(teal.b, 1 / 255 / 2));
        // белый фон вида, заданный числами, остаться не должен (он мигал бы вместо бирюзового)
        expect(
          RegExp(r'<color key="backgroundColor"[^>]*(red="1"|white="1")')
              .hasMatch(xml),
          isFalse,
          reason: 'жёсткий белый фон вида',
        );
      });
    }
  });

  group('надпись на экране запуска: набор LaunchImage', () {
    const dir = 'ios/Runner/Assets.xcassets/LaunchImage.imageset';

    /// Ширина и высота PNG из заголовка (IHDR).
    (int, int) pngSize(String path) {
      final b = File(path).readAsBytesSync();
      final d = ByteData.sublistView(b);
      return (d.getUint32(16), d.getUint32(20));
    }

    test('три масштаба: ширина 220, 440 и 660 px, пропорции надписи', () {
      final sizes = {
        '$dir/LaunchImage.png': 220,
        '$dir/LaunchImage@2x.png': 440,
        '$dir/LaunchImage@3x.png': 660,
      };
      sizes.forEach((path, width) {
        final (w, h) = pngSize(path);
        expect(w, width, reason: path);
        expect(h / w, closeTo(niysaWordmarkHeight / niysaWordmarkWidth, 0.01));
      });
    });

    test('Contents.json перечисляет 1x, 2x и 3x с теми же файлами', () {
      final images =
          (json.decode(File('$dir/Contents.json').readAsStringSync())
                  as Map<String, dynamic>)['images']
              as List;
      expect(
        {for (final i in images) (i as Map)['scale']: i['filename']},
        {
          '1x': 'LaunchImage.png',
          '2x': 'LaunchImage@2x.png',
          '3x': 'LaunchImage@3x.png',
        },
      );
    });

    test('LaunchScreen.storyboard: размер 220 x 82 pt и вывод по центру', () {
      final xml = File(_launch).readAsStringSync();
      expect(
        xml,
        contains('<image name="LaunchImage" width="220" height="82"/>'),
      );
      expect(xml, contains('firstAttribute="centerX"'));
      expect(xml, contains('firstAttribute="centerY"'));
      final (w, h) = pngSize('$dir/LaunchImage.png');
      expect((w, h), (220, 82));
    });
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
