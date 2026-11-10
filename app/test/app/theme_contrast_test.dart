import 'dart:math' as math;

import 'package:app/app/theme.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:app/features/overview/ui/insight_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/overview_fixture.dart';

// Тема из палитры макета (docs/design/DESIGN.md): значения темы, контраст пар текст/фон (не ниже 4,5:1) и границ
// элементов управления (не ниже 3:1). Спецификация (список пар и пороги) записана здесь отдельно от кода темы.

double _channel(double c) =>
    c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color c) =>
    0.2126 * _channel(c.r) + 0.7152 * _channel(c.g) + 0.0722 * _channel(c.b);

/// Контраст по WCAG 2.x.
double contrast(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  final hi = math.max(la, lb), lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

const _text = 4.5;
const _border = 3.0;

void main() {
  group('контраст текста: пара текст/фон не ниже 4,5:1', () {
    final pairs = <String, (Color, Color)>{
      'основной на фоне экрана': (AppColors.text, AppColors.background),
      'основной на карточке': (AppColors.text, AppColors.card),
      'второстепенный на фоне': (AppColors.textSecondary, AppColors.background),
      'второстепенный на карточке': (AppColors.textSecondary, AppColors.card),
      'второстепенный на плашке': (AppColors.textSecondary, AppColors.note),
      'подсказка в поле': (AppColors.hint, AppColors.card),
      'акцент (ссылки, «Выйти», «Повторить») на фоне': (
        AppColors.accent,
        AppColors.background,
      ),
      'акцент на карточке': (AppColors.accent, AppColors.card),
      'акцент на светлой подложке': (AppColors.accent, AppColors.accentTint),
      'белый на акценте (кнопка)': (Colors.white, AppColors.accent),
      'белый на нажатой кнопке': (Colors.white, AppColors.accentPressed),
      'неактивная кнопка': (AppColors.textSecondary, AppColors.disabledButton),
      'ошибка на фоне': (AppColors.error, AppColors.background),
      'ошибка на карточке': (AppColors.error, AppColors.card),
      'ярлык «Требует внимания»': (
        AppColors.alertText,
        AppColors.alertBackground,
      ),
      'текст карточки «Требует внимания»': (
        AppColors.text,
        AppColors.alertBackground,
      ),
      'ярлык «Всё в порядке»': (AppColors.calmText, AppColors.calmBackground),
      'текст карточки «Всё в порядке»': (
        AppColors.text,
        AppColors.calmBackground,
      ),
      'нейтральный ярлык на карточке': (AppColors.noteText, AppColors.card),
      'нейтральный ярлык на плашке': (AppColors.noteText, AppColors.note),
      'рост остатка': (AppColors.calmText, AppColors.card),
      'снижение остатка': (AppColors.warnText, AppColors.card),
      'значок-предупреждение': (AppColors.warnText, AppColors.warnBackground),
      'значок строки «Также отмечено»': (
        InsightLook.alertForeground,
        AppColors.card,
      ),
    };
    pairs.forEach((name, pair) {
      test(name, () {
        expect(
          contrast(pair.$1, pair.$2),
          greaterThanOrEqualTo(_text),
          reason: '$name: ${contrast(pair.$1, pair.$2).toStringAsFixed(2)}:1',
        );
      });
    });

    test('те же пары из самой темы (ColorScheme)', () {
      final s = buildAppTheme().colorScheme;
      for (final (name, a, b) in <(String, Color, Color)>[
        ('onSurface/surface', s.onSurface, s.surface),
        ('onSurfaceVariant/surface', s.onSurfaceVariant, s.surface),
        ('onPrimary/primary', s.onPrimary, s.primary),
        ('onError/error', s.onError, s.error),
        ('error/surface', s.error, s.surface),
        ('primary/surface', s.primary, s.surface),
        (
          'onPrimaryContainer/primaryContainer',
          s.onPrimaryContainer,
          s.primaryContainer,
        ),
        (
          'onSecondaryContainer/secondaryContainer',
          s.onSecondaryContainer,
          s.secondaryContainer,
        ),
        (
          'onSurface/фон экрана',
          s.onSurface,
          buildAppTheme().scaffoldBackgroundColor,
        ),
        (
          'onSurfaceVariant/фон экрана',
          s.onSurfaceVariant,
          buildAppTheme().scaffoldBackgroundColor,
        ),
      ]) {
        expect(contrast(a, b), greaterThanOrEqualTo(_text), reason: name);
      }
    });

    test('карточка инсайта в каждом виде: ярлык и главный текст читаются', () {
      final scheme = buildAppTheme().colorScheme;
      for (final variant in InsightVariant.values) {
        final look = InsightLook.of(
          card(variant: variant, status: InsightStatus.flag),
          scheme,
        );
        expect(
          contrast(look.foreground, look.background),
          greaterThanOrEqualTo(_text),
          reason: 'ярлык, $variant',
        );
        expect(
          contrast(scheme.onSurface, look.background),
          greaterThanOrEqualTo(_text),
          reason: 'главный текст, $variant',
        );
      }
    });
  });

  group('границы элементов управления не ниже 3:1 к обоим соседям', () {
    // Сосед снаружи — фон экрана, внутри — заливка элемента.
    test('рамка поля ввода: к фону экрана и к белой заливке', () {
      for (final other in [AppColors.background, AppColors.card]) {
        expect(
          contrast(AppColors.fieldBorder, other),
          greaterThanOrEqualTo(_border),
        );
      }
    });

    test('рамка поля в фокусе и при ошибке', () {
      for (final c in [AppColors.accent, AppColors.error]) {
        for (final other in [AppColors.background, AppColors.card]) {
          expect(contrast(c, other), greaterThanOrEqualTo(_border));
        }
      }
    });

    test('рамка неактивной кнопки и кнопки «Выйти»/«Повторить» с рамкой', () {
      expect(
        contrast(AppColors.fieldBorder, AppColors.background),
        greaterThanOrEqualTo(_border),
      );
      expect(
        contrast(AppColors.fieldBorder, AppColors.card),
        greaterThanOrEqualTo(_border),
      );
    });

    test('заливка неактивной кнопки без рамки не отличалась бы от фона: рамка нужна', () {
      expect(
        contrast(AppColors.disabledButton, AppColors.background),
        lessThan(_border),
      );
    });

    test('рамка карточки декоративная: контраст ниже 3:1 допустим, содержимое подписано', () {
      expect(contrast(AppColors.cardBorder, AppColors.card), lessThan(_border));
    });
  });

  group('значения темы из макета', () {
    final theme = buildAppTheme();

    test('светлая тема Material 3, фон и палитра', () {
      expect(theme.brightness, Brightness.light);
      expect(theme.useMaterial3, isTrue);
      expect(theme.scaffoldBackgroundColor, const Color(0xFFF6F5F0));
      final s = theme.colorScheme;
      expect(s.primary, const Color(0xFF0F5E6E));
      expect(s.onSurface, const Color(0xFF17212B));
      expect(s.onSurfaceVariant, const Color(0xFF596270));
      expect(s.surface, const Color(0xFFFFFFFF));
      expect(s.outline, const Color(0xFF7C828C));
      expect(s.outlineVariant, const Color(0xFFE3E0D6));
      expect(s.error, const Color(0xFFA32A1C));
      expect(s.surfaceContainerHighest, const Color(0xFFECEAE0));
    });

    test('размеры текста: размер и строка', () {
      double line(TextStyle? s) => s!.fontSize! * s.height!;
      final t = theme.textTheme;
      for (final (name, style, size, lineHeight)
          in <(String, TextStyle?, double, double)>[
            ('остаток', t.displaySmall, 32, 40),
            ('заголовок экрана', t.headlineLarge, 28, 34),
            ('заголовок входа', t.headlineMedium, 26, 32),
            ('заголовок состояния', t.headlineSmall, 24, 30),
            ('заголовок блока', t.titleMedium, 15, 20),
            ('заголовок карточки', t.titleSmall, 13, 18),
            ('текст инсайта', t.bodyLarge, 16, 23),
            ('основной', t.bodyMedium, 15, 21),
            ('пояснение', t.bodySmall, 13, 19),
            ('кнопка', t.labelLarge, 16, 22),
          ]) {
        expect(style!.fontSize, size, reason: name);
        expect(line(style), closeTo(lineHeight, 1e-9), reason: name);
      }
      expect(t.displaySmall!.fontWeight, FontWeight.w700);
      expect(t.headlineLarge!.fontWeight, FontWeight.w700);
      expect(t.titleMedium!.fontWeight, FontWeight.w600);
      expect(t.bodyLarge!.fontWeight, FontWeight.w400);
      // шрифт системный: семейство не задано
      expect(t.bodyMedium!.fontFamily, isNot('Inter'));
    });

    test('основная кнопка: высота 52, радиус 14, цвета по состояниям', () {
      final style = theme.filledButtonTheme.style!;
      expect(style.minimumSize!.resolve({}), const Size(64, 52));
      final shape = style.shape!.resolve({}) as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(14));
      expect(style.backgroundColor!.resolve({}), AppColors.accent);
      expect(
        style.backgroundColor!.resolve({WidgetState.pressed}),
        AppColors.accentPressed,
      );
      expect(
        style.backgroundColor!.resolve({WidgetState.disabled}),
        AppColors.disabledButton,
      );
      expect(style.foregroundColor!.resolve({}), Colors.white);
      expect(
        style.foregroundColor!.resolve({WidgetState.disabled}),
        AppColors.textSecondary,
      );
      expect(style.side!.resolve({}), BorderSide.none);
      expect(
        style.side!.resolve({WidgetState.disabled})!.color,
        AppColors.fieldBorder,
      );
    });

    test(
      'кнопка с рамкой: область нажатия не меньше 44, рамка не светлее 3:1',
      () {
        final style = theme.outlinedButtonTheme.style!;
        expect(
          style.minimumSize!.resolve({})!.height,
          greaterThanOrEqualTo(44),
        );
        expect(style.side!.resolve({}), isNotNull);
        expect(style.side!.resolve({})!.color, AppColors.fieldBorder);
        expect(style.foregroundColor!.resolve({}), AppColors.accent);
        expect(
          style.foregroundColor!.resolve({WidgetState.pressed}),
          AppColors.accentPressed,
        );
      },
    );

    test(
      'поле ввода: радиус 14, рамка 1,5, в фокусе акцент, при ошибке красная',
      () {
        final d = theme.inputDecorationTheme;
        OutlineInputBorder border(InputBorder? b) => b! as OutlineInputBorder;
        for (final b in [d.border, d.enabledBorder, d.disabledBorder]) {
          expect(border(b).borderRadius, BorderRadius.circular(14));
          expect(border(b).borderSide.color, AppColors.fieldBorder);
          expect(border(b).borderSide.width, 1.5);
        }
        expect(border(d.focusedBorder).borderSide.color, AppColors.accent);
        expect(border(d.errorBorder).borderSide.color, AppColors.error);
        expect(border(d.errorBorder).borderSide.width, 2);
        expect(fieldErrorBorder.borderSide.color, AppColors.error);
        expect(fieldErrorBorder.borderRadius, BorderRadius.circular(14));
        expect(d.filled, isTrue);
        expect(d.fillColor, AppColors.card);
      },
    );

    test('карточка: белая, рамка 1, радиус 16', () {
      final d = cardDecoration();
      expect(d.color, AppColors.card);
      expect(d.borderRadius, BorderRadius.circular(16));
      expect((d.border! as Border).top.color, AppColors.cardBorder);
      expect((d.border! as Border).top.width, 1);
    });
  });
}
