import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Охрана брендовых экранов (этап 8Б): цвета только из `BrandColors` (общая охрана `theme_colors_guard_test.dart` держит это для всего
// `lib/`, здесь она повторена на брендовых файлах с положительными контролями), нет тяжёлых размытий (`BackdropFilter`,
// `ImageFilter.blur`, `MaskFilter.blur`) ни в Dart, ни в нативной заставке (`UIVisualEffectView`, `UIBlurEffect`), печать только в
// журнале `[COVER]` и только за флагом.

const List<String> _brandFiles = [
  'lib/features/auth/ui/splash_screen.dart',
  'lib/features/auth/ui/pin_pad.dart',
  'lib/features/auth/ui/pin_frame.dart',
  'lib/features/auth/ui/pin_setup_screens.dart',
  'lib/features/auth/ui/lock_screen.dart',
  'lib/features/auth/ui/intro/intro_layer.dart',
  'lib/features/auth/ui/intro/intro_painter.dart',
  'lib/features/auth/ui/intro/intro_gate.dart',
  'lib/features/auth/ui/intro/intro_geometry.dart',
  'lib/features/auth/ui/intro/greeting_line.dart',
  'lib/app/brand/collapse_timeline.dart',
  'lib/app/brand/collapse_form.dart',
  'lib/app/brand/glow_backdrop.dart',
  'lib/app/brand/niysa_letters.dart',
  'lib/app/brand/face_id_icon.dart',
  'lib/app/brand/hero_stage.dart',
  'lib/features/overview/ui/hero_card.dart',
  // свет плашки магазинов (слои заливки без размытия-фильтра)
  'lib/features/stores/ui/store_plate.dart',
];

String _code(String path) => File(path)
    .readAsLinesSync()
    .map(
      (l) => l.trimLeft().startsWith('//')
          ? ''
          : l.replaceFirst(RegExp(r'\s//.*$'), ''),
    )
    .join('\n');

/// Исключения 8Е: размытие эмблемы (одно на всю эмблему, пока она появляется) и мягкая маска у букв, которые ещё в пути (без
/// `ImageFiltered` и `saveLayer` на букву).
const Map<String, Set<String>> _allowedBlur = {
  'lib/features/auth/ui/intro/intro_layer.dart': {
    'ImageFilter.blur',
    'ImageFilter (любой)',
  },
  'lib/features/auth/ui/intro/greeting_line.dart': {'MaskFilter.blur'},
  // ореол свечения по краю формы схлопывания (8И): один слой `MaskFilter.blur` под формой, без `BackdropFilter`
  'lib/app/brand/collapse_form.dart': {'MaskFilter.blur'},
};

final Map<String, RegExp> _forbidden = {
  'BackdropFilter': RegExp(r'\bBackdropFilter\b'),
  'ImageFilter.blur': RegExp(r'ImageFilter\.blur'),
  'ImageFilter (любой)': RegExp(r'\bImageFilter\b'),
  'MaskFilter.blur': RegExp(r'MaskFilter\.blur'),
  'Color(0x…)': RegExp(r'\bColor\s*\('),
  '0xAARRGGBB': RegExp(r'\b0x[0-9a-fA-F]{8}\b'),
  'Colors.*': RegExp(r'\bColors\.'),
};

void main() {
  group('положительные контроли: охрана видит каждый запрещённый вид', () {
    const samples = {
      'BackdropFilter': 'BackdropFilter(filter: x)',
      'ImageFilter.blur': 'ImageFilter.blur(sigmaX: 3)',
      'MaskFilter.blur': 'MaskFilter.blur(BlurStyle.normal, 4)',
      'Color(0x…)': 'final c = Color(0xFF112233);',
      '0xAARRGGBB': 'const v = 0xFF112233;',
      'Colors.*': 'Colors.red',
    };
    samples.forEach((name, sample) {
      test(name, () => expect(_forbidden[name]!.hasMatch(sample), isTrue));
    });
  });

  group('брендовые файлы', () {
    for (final path in _brandFiles) {
      test(path, () {
        expect(File(path).existsSync(), isTrue, reason: 'файл на месте');
        final code = _code(path);
        final hits = [
          for (final e in _forbidden.entries)
            if (e.value.hasMatch(code) &&
                !(_allowedBlur[path]?.contains(e.key) ?? false))
              e.key,
        ];
        expect(hits, isEmpty);
      });
    }

    test(
      'размытие 8Е: у эмблемы одно, у букв только маска без фильтров на букву',
      () {
        final layer = _code('lib/features/auth/ui/intro/intro_layer.dart');
        expect(RegExp(r'ImageFilter\.blur\(').allMatches(layer).length, 1);
        expect(layer, contains('emblem.blur > 0.05'));
        final letters = _code('lib/features/auth/ui/intro/greeting_line.dart');
        expect(letters, contains('MaskFilter.blur'));
        expect(letters.contains('ImageFiltered'), isFalse);
        expect(letters.contains('ImageFilter'), isFalse);
        expect(letters.contains('saveLayer'), isFalse);
        expect(letters.contains('BackdropFilter'), isFalse);
        // у карточки, свечений и painter-а слоя блюра нет совсем
        // ореол по краю формы: один `MaskFilter.blur` в общей функции формы; у карточки и слоя фильтров нет
        final form = _code('lib/app/brand/collapse_form.dart');
        expect(RegExp(r'MaskFilter\.blur\(').allMatches(form).length, 1);
        expect(form.contains('ImageFilter'), isFalse);
        expect(form.contains('BackdropFilter'), isFalse);
        expect(form.contains('saveLayer'), isFalse);
        final card = _code('lib/features/overview/ui/hero_card.dart');
        expect(card.contains('MaskFilter'), isFalse);
        expect(card.contains('ImageFilter'), isFalse);
        expect(card.contains('BackdropFilter'), isFalse);
        for (final f in [
          'lib/app/brand/glow_backdrop.dart',
          'lib/features/auth/ui/intro/intro_painter.dart',
        ]) {
          final code = _code(f);
          expect(code.contains('ImageFilter'), isFalse, reason: f);
          expect(code.contains('MaskFilter'), isFalse, reason: f);
        }
      },
    );

    test('свечения фона только радиальные градиенты (блюр допущен лишь в ореоле по краю формы, см. выше)', () {
      expect(
        _code('lib/app/brand/glow_backdrop.dart'),
        contains('Gradient.radial'),
      );
    });
  });

  group('нативная крышка', () {
    String native() {
      final text = File('ios/Runner/AppDelegate.swift').readAsStringSync();
      return text
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
    }

    test('в AppDelegate.swift блюр 7Ж, а не брендовая заставка (этап 8Г)', () {
      final code = native();
      expect(code, contains('UIVisualEffectView'));
      expect(code, contains('UIBlurEffect'));
      expect(code, contains('.systemThinMaterial'));
      expect(code, contains('blurIntensity: CGFloat = 0.6'));
      expect(code, contains('tintAlpha: CGFloat = 0.12'));
      expect(code, contains('UIViewPropertyAnimator'));
      // ресурсов заставки в крышке нет (LaunchScreen.storyboard живёт отдельно)
      expect(code.contains('LaunchBackground'), isFalse);
      expect(code.contains('LaunchImage'), isFalse);
      expect(code.contains('imageView'), isFalse);
    });

    test(
      'принудительная отрисовка до ответа системе и события для журнала',
      () {
        final code = native();
        expect(code, contains('CATransaction.flush()'));
        expect(code, contains('layoutIfNeeded()'));
        expect(code, contains('onEvent'));
        expect(code, contains('"screenShown"'));
        expect(code.contains('"release"'), isFalse);
      },
    );

    test('в приложении нет вызова release, только подтверждение кадра', () {
      final channel = File('lib/app/privacy_cover_channel.dart')
          .readAsStringSync();
      expect(channel, contains("'screenShown'"));
      expect(channel.contains("'release'"), isFalse);
    });
  });

  group('печать', () {
    test('debugPrint только в журнале заставки, и он за флагом COVER_LOG', () {
      final hits = [
        for (final f in Directory(
          'lib',
        ).listSync(recursive: true).whereType<File>())
          if (f.path.endsWith('.dart') &&
              RegExp(r'debugPrint\s*\(').hasMatch(_code(f.path)))
            f.path,
      ];
      expect(hits, ['lib/app/cover_log.dart']);
      final log = File('lib/app/cover_log.dart').readAsStringSync();
      expect(log, contains("bool.fromEnvironment('COVER_LOG')"));
      expect(log, contains('if (!enabled) return;'));
    });

    test('run_on_phone.sh передаёт флаг только при DEMO_COVER_LOG=1', () {
      final script = File('integration_test/run_on_phone.sh')
          .readAsStringSync();
      expect(script, contains('DEMO_COVER_LOG'));
      expect(script, contains('--dart-define=COVER_LOG=true'));
      expect(
        RegExp(r'if \[ "\$\{DEMO_COVER_LOG:-0\}" = "1" \]').hasMatch(script),
        isTrue,
      );
    });
  });
}
