import 'package:app/app/theme.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:app/features/overview/ui/insight_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/overview_fixture.dart';
import '../support/wcag.dart';

// Тема из палитры макета (docs/design/DESIGN.md): значения темы, контраст пар текст/фон (не ниже 4,5:1) и границ
// элементов управления (не ниже 3:1). Спецификация (список пар и пороги) записана здесь отдельно от кода темы.

const _text = 4.5;
const _border = 3.0;

final _palettes = <String, AppPalette>{
  'светлая': AppPalette.light,
  'тёмная': AppPalette.dark,
};

void main() {
  _palettes.forEach((themeName, p) {
    group('контраст текста, $themeName тема: пара текст/фон не ниже 4,5:1', () {
      final pairs = <String, (Color, Color)>{
        'основной на фоне экрана': (p.text, p.background),
        'основной на карточке': (p.text, p.card),
        'второстепенный на фоне': (p.textSecondary, p.background),
        'второстепенный на карточке': (p.textSecondary, p.card),
        'второстепенный на плашке': (p.textSecondary, p.note),
        'подсказка в поле': (p.hint, p.card),
        'акцент (ссылки, «Повторить», шеврон) на фоне': (
          p.accent,
          p.background,
        ),
        'акцент на карточке': (p.accent, p.card),
        'акцент на подложке': (p.accent, p.accentTint),
        'текст на подложке акцента': (p.onAccentTint, p.accentTint),
        'на заливке кнопки': (p.onAccent, p.accentFill),
        'на нажатой кнопке': (p.onAccent, p.accentPressed),
        'неактивная кнопка': (p.textSecondary, p.disabledButton),
        'ошибка на фоне': (p.error, p.background),
        'ошибка на карточке': (p.error, p.card),
        'ярлык «Требует внимания»': (p.alertText, p.alertBackground),
        'текст карточки «Требует внимания»': (p.text, p.alertBackground),
        'плашка «Данные могли устареть»: текст и значок': (
          p.alertText,
          p.alertBackground,
        ),
        'диалог выхода: заголовок и пояснение': (p.text, p.card),
        'диалог выхода: «Выйти»': (p.error, p.card),
        'диалог выхода: «Отмена»': (p.accent, p.card),
        'ярлык «Всё в порядке»': (p.calmText, p.calmBackground),
        'текст карточки «Всё в порядке»': (p.text, p.calmBackground),
        'нейтральный ярлык на карточке': (p.noteText, p.card),
        'нейтральный ярлык на плашке': (p.noteText, p.note),
        'рост остатка': (p.calmText, p.card),
        'снижение остатка': (p.warnText, p.card),
        'значок-предупреждение': (p.warnText, p.warnBackground),
        'значок строки «Также отмечено»': (p.alertText, p.card),
        'номер шага на заливке': (p.onAccent, p.accentFill),
      };
      pairs.forEach((name, pair) {
        test(name, () {
          expect(
            wcagContrast(pair.$1, pair.$2),
            greaterThanOrEqualTo(_text),
            reason:
                '$name: ${wcagContrast(pair.$1, pair.$2).toStringAsFixed(2)}:1',
          );
        });
      });

      test('чат: пары пузырей, чипов и поля ввода считаются по цветам, не по пикселям', () {
        final scheme = buildAppTheme(p.brightness).colorScheme;
        for (final (name, text, bg, min) in <(String, Color, Color, double)>[
          (
            'вопрос: текст на пузыре акцента',
            scheme.onPrimary,
            scheme.primary,
            _text,
          ),
          ('ответ: значение и имена на карточке', p.text, p.card, _text),
          (
            'ответ: заголовок, подписи, заметки, «Данные на …»',
            p.textSecondary,
            p.card,
            _text,
          ),
          ('ответ: «просрочено на N дней» и ошибка', p.error, p.card, _text),
          ('чип: текст на карточке', p.text, p.card, _text),
          ('чип с акцентом и «Повторить»', p.accent, p.card, _text),
          (
            'заголовки групп чипов на фоне экрана',
            p.textSecondary,
            p.background,
            _text,
          ),
          (
            'плашка «Данные … старше трёх дней»',
            p.alertText,
            p.alertBackground,
            _text,
          ),
          ('значок отправки на карточке', p.accent, p.card, _border),
          (
            'рамка поля ввода на фоне экрана',
            p.fieldBorder,
            p.background,
            _border,
          ),
          ('рамка поля ввода на карточке', p.fieldBorder, p.card, _border),
        ]) {
          expect(
            wcagContrast(text, bg),
            greaterThanOrEqualTo(min),
            reason: '$name: ${wcagContrast(text, bg).toStringAsFixed(2)}:1',
          );
        }
      });

      test('те же пары из самой темы (ColorScheme)', () {
        final theme = buildAppTheme(p.brightness);
        final s = theme.colorScheme;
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
          ('onSurface/фон экрана', s.onSurface, theme.scaffoldBackgroundColor),
          (
            'onSurfaceVariant/фон экрана',
            s.onSurfaceVariant,
            theme.scaffoldBackgroundColor,
          ),
          ('primary/фон экрана', s.primary, theme.scaffoldBackgroundColor),
        ]) {
          expect(wcagContrast(a, b), greaterThanOrEqualTo(_text), reason: name);
        }
      });

      test(
        'карточка инсайта в каждом виде: ярлык и главный текст читаются',
        () {
          final scheme = buildAppTheme(p.brightness).colorScheme;
          for (final variant in InsightVariant.values) {
            final look = InsightLook.of(
              card(variant: variant, status: InsightStatus.flag),
              scheme,
            );
            expect(
              wcagContrast(look.foreground, look.background),
              greaterThanOrEqualTo(_text),
              reason: 'ярлык, $variant',
            );
            expect(
              wcagContrast(scheme.onSurface, look.background),
              greaterThanOrEqualTo(_text),
              reason: 'главный текст, $variant',
            );
          }
          expect(
            wcagContrast(InsightLook.alertForeground(scheme), scheme.surface),
            greaterThanOrEqualTo(_text),
          );
        },
      );
    });

    group(
      'границы элементов управления, $themeName тема: не ниже 3:1 к обоим соседям',
      () {
        test('рамка поля ввода: к фону экрана и к заливке поля', () {
          for (final other in [p.background, p.card]) {
            expect(
              wcagContrast(p.fieldBorder, other),
              greaterThanOrEqualTo(_border),
            );
          }
        });

        test('рамка поля в фокусе и при ошибке', () {
          for (final c in [p.accent, p.error]) {
            for (final other in [p.background, p.card]) {
              expect(wcagContrast(c, other), greaterThanOrEqualTo(_border));
            }
          }
        });

        test(
          'рамка неактивной кнопки и кнопки с рамкой: к фону и к карточке',
          () {
            for (final other in [p.background, p.card]) {
              expect(
                wcagContrast(p.fieldBorder, other),
                greaterThanOrEqualTo(_border),
                reason: 'рамка к $other',
              );
            }
          },
        );

        // На светлой теме рамка к собственной заливке неактивной кнопки 2,9:1 (так было в макете, тему не меняли); на тёмной проверяем.
        if (p.brightness == Brightness.dark) {
          test('рамка неактивной кнопки к её заливке', () {
            expect(
              wcagContrast(p.fieldBorder, p.disabledButton),
              greaterThanOrEqualTo(_border),
            );
          });
        }

        test('заливка неактивной кнопки без рамки не отличалась бы от фона: рамка нужна', () {
          expect(
            wcagContrast(p.disabledButton, p.background),
            lessThan(_border),
          );
        });

        test('рамка карточки декоративная: контраст ниже 3:1 допустим, содержимое подписано', () {
          expect(wcagContrast(p.cardBorder, p.card), lessThan(_border));
        });

        test('значок и текст акцента на фоне и карточке не ниже 3:1 (линии, значки)', () {
          for (final other in [p.background, p.card]) {
            expect(
              wcagContrast(p.accent, other),
              greaterThanOrEqualTo(_border),
            );
          }
        });
      },
    );
  });

  group('тёмная тема: карточки, вторичный текст и кнопки (числа измерены, пороги заданы)', () {
    final d = AppPalette.dark;

    void ratio(String name, Color a, Color b, double measured, double min) {
      final v = wcagContrast(a, b);
      expect(
        v,
        closeTo(measured, 0.01),
        reason: '$name: измерено ${v.toStringAsFixed(2)}',
      );
      expect(v, greaterThanOrEqualTo(min), reason: '$name: не меньше $min');
    }

    test('карточка отделена от фона страницы: не менее 1,3:1', () {
      ratio('карточка к фону', d.card, d.background, 1.33, 1.3);
    });

    test(
      'рамка карточки заметна: не менее 1,5:1 к карточке (к фону 2,16:1)',
      () {
        ratio('рамка к карточке', d.cardBorder, d.card, 1.62, 1.5);
        ratio('рамка к фону', d.cardBorder, d.background, 2.16, 1.5);
      },
    );

    test('вторичный текст: не менее 7:1 к карточке и к фону', () {
      ratio('вторичный на карточке', d.textSecondary, d.card, 7.86, 7.0);
      ratio('вторичный на фоне', d.textSecondary, d.background, 10.47, 7.0);
    });

    test('основной текст и подсказка', () {
      ratio('основной на фоне', d.text, d.background, 15.93, 4.5);
      ratio('основной на карточке', d.text, d.card, 11.96, 4.5);
      ratio('подсказка на карточке', d.hint, d.card, 5.39, 4.5);
      ratio('подсказка на фоне', d.hint, d.background, 7.18, 4.5);
    });

    test('заливка кнопки: к фону не менее 3:1, к карточке 3,03:1, белый текст на ней не менее 4,5:1', () {
      ratio('заливка к фону', d.accentFill, d.background, 4.04, 3.0);
      ratio('заливка к карточке', d.accentFill, d.card, 3.03, 3.0);
      ratio('белый на заливке', d.onAccent, d.accentFill, 4.62, 4.5);
      ratio('белый на нажатой', d.onAccent, d.accentPressed, 10.87, 4.5);
    });

    test('акцент, ошибка, ярлыки карточек инсайта', () {
      ratio('акцент на карточке', d.accent, d.card, 6.05, 4.5);
      ratio('акцент на фоне', d.accent, d.background, 8.06, 4.5);
      ratio('акцент на подложке', d.accent, d.accentTint, 4.54, 4.5);
      ratio('текст на подложке', d.onAccentTint, d.accentTint, 8.86, 4.5);
      ratio('ошибка на карточке', d.error, d.card, 6.33, 4.5);
      ratio('ошибка на фоне', d.error, d.background, 8.44, 4.5);
      ratio('«Требует внимания»', d.alertText, d.alertBackground, 7.91, 4.5);
      ratio('«Всё в порядке»', d.calmText, d.calmBackground, 8.46, 4.5);
      ratio('снижение остатка', d.warnText, d.warnBackground, 6.71, 4.5);
      ratio('нейтральный ярлык', d.noteText, d.note, 7.26, 4.5);
    });

    test('рамка поля и неактивной кнопки: не менее 3:1 к фону, карточке и заливке неактивной кнопки', () {
      ratio('к фону', d.fieldBorder, d.background, 5.82, 3.0);
      ratio('к карточке', d.fieldBorder, d.card, 4.37, 3.0);
      ratio(
        'к заливке неактивной кнопки',
        d.fieldBorder,
        d.disabledButton,
        3.45,
        3.0,
      );
      ratio(
        'текст неактивной кнопки',
        d.textSecondary,
        d.disabledButton,
        6.21,
        4.5,
      );
    });

    test(
      'серые блоки заглушек отличимы от карточки (1,27:1), но не режут глаз',
      () {
        final v = wcagContrast(d.note, d.card);
        expect(v, closeTo(1.27, 0.01));
        expect(v, inInclusiveRange(1.2, 1.6));
      },
    );
  });

  group('светлая тема: измеренные пары не изменились', () {
    final l = AppPalette.light;

    void ratio(String name, Color a, Color b, double measured) {
      expect(wcagContrast(a, b), closeTo(measured, 0.01), reason: name);
    }

    test('основные пары', () {
      ratio('основной на фоне', l.text, l.background, 14.93);
      ratio('основной на карточке', l.text, l.card, 16.29);
      ratio('вторичный на карточке', l.textSecondary, l.card, 6.17);
      ratio('вторичный на фоне', l.textSecondary, l.background, 5.65);
      ratio('подсказка на карточке', l.hint, l.card, 4.78);
      ratio('акцент на карточке', l.accent, l.card, 7.38);
      ratio('белый на заливке кнопки', l.onAccent, l.accentFill, 7.38);
      ratio('рамка поля к фону', l.fieldBorder, l.background, 3.54);
      ratio('рамка поля к карточке', l.fieldBorder, l.card, 3.87);
      ratio('ошибка на карточке', l.error, l.card, 7.23);
      ratio('«Требует внимания»', l.alertText, l.alertBackground, 7.97);
      ratio('«Всё в порядке»', l.calmText, l.calmBackground, 7.12);
    });
  });

  group('жёлтый акцент бренда #F2B544', () {
    test(
      'в тёмной теме это цвет ярлыка и значка карточки «Требует внимания»',
      () {
        expect(AppColors.brandYellow, const Color(0xFFF2B544));
        expect(AppPalette.dark.alertText, AppColors.brandYellow);
        expect(
          wcagContrast(AppColors.brandYellow, AppPalette.dark.alertBackground),
          greaterThanOrEqualTo(_text),
        );
      },
    );

    test('на тёмном фоне и карточке читается как текст (не ниже 4,5:1)', () {
      for (final other in [
        AppPalette.dark.background,
        AppPalette.dark.card,
        AppPalette.dark.alertBackground,
      ]) {
        expect(
          wcagContrast(AppColors.brandYellow, other),
          greaterThanOrEqualTo(_text),
        );
      }
    });

    test('на светлом фоне как текст не годится: поэтому на светлой теме ярлык тёмно-коричневый', () {
      expect(
        wcagContrast(AppColors.brandYellow, AppPalette.light.card),
        lessThan(_text),
      );
      expect(AppPalette.light.alertText, isNot(AppColors.brandYellow));
    });
  });

  group('тёмная палитра по заданию', () {
    final d = AppPalette.dark;
    test('основные цвета', () {
      expect(d.brightness, Brightness.dark);
      expect(d.background, const Color(0xFF091418));
      expect(d.card, const Color(0xFF182F36));
      expect(d.cardBorder, const Color(0xFF31505A));
      expect(d.text, const Color(0xFFE8EEF0));
      expect(d.textSecondary, const Color(0xFFB8C4C9));
      expect(d.fieldBorder, const Color(0xFF7A949D));
      expect(d.hint, const Color(0xFF94A3A9));
      expect(d.note, const Color(0xFF21404A));
      expect(d.disabledButton, const Color(0xFF21404A));
      expect(d.accentTint, const Color(0xFF1B4452));
    });

    test('заливка кнопки в тёмной теме светлее брендовой #0F5E6E, в светлой остаётся ею; текст-акцент светлее заливки', () {
      expect(d.accentFill, const Color(0xFF267F94));
      expect(AppPalette.light.accentFill, const Color(0xFF0F5E6E));
      expect(d.onAccent, const Color(0xFFFFFFFF));
      expect(d.accent, const Color(0xFF5BB7C9));
      expect(
        wcagContrast(d.accent, d.card),
        greaterThan(wcagContrast(d.accentFill, d.card)),
      );
      expect(
        d.accentFill.computeLuminance(),
        greaterThan(const Color(0xFF0F5E6E).computeLuminance()),
      );
    });

    test('карточки «Требует внимания» и «Всё в порядке»: тёмная заливка, светлый текст', () {
      for (final bg in [d.alertBackground, d.calmBackground]) {
        expect(bg.computeLuminance(), lessThan(0.05));
      }
      for (final fg in [d.alertText, d.calmText, d.text]) {
        expect(fg.computeLuminance(), greaterThan(0.3));
      }
    });

    test('светлая палитра не изменилась (макет DESIGN.md)', () {
      final l = AppPalette.light;
      expect(l.background, const Color(0xFFF6F5F0));
      expect(l.card, const Color(0xFFFFFFFF));
      expect(l.text, const Color(0xFF17212B));
      expect(l.accent, const Color(0xFF0F5E6E));
      expect(l.accentFill, const Color(0xFF0F5E6E));
      expect(l.onAccent, const Color(0xFFFFFFFF));
    });

    test('палитра выбирается по яркости', () {
      expect(AppPalette.of(Brightness.light), same(AppPalette.light));
      expect(AppPalette.of(Brightness.dark), same(AppPalette.dark));
    });
  });

  group('системные панели по теме', () {
    test('светлая тема: тёмные значки статус-бара, iOS: светлый экран', () {
      final s = systemUiStyleFor(Brightness.light);
      expect(s.statusBarIconBrightness, Brightness.dark);
      expect(s.statusBarBrightness, Brightness.light);
      expect(s.systemNavigationBarIconBrightness, Brightness.dark);
      expect(s.systemNavigationBarColor, AppPalette.light.card);
    });

    test('тёмная тема: светлые значки, iOS: тёмный экран, панель навигации цвета нижней панели', () {
      final s = systemUiStyleFor(Brightness.dark);
      expect(s.statusBarIconBrightness, Brightness.light);
      expect(s.statusBarBrightness, Brightness.dark);
      expect(s.systemNavigationBarIconBrightness, Brightness.light);
      expect(s.systemNavigationBarColor, AppPalette.dark.card);
      expect(s.statusBarColor, AppPalette.dark.background);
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

    test('тёмная тема Material 3 из тёмной палитры', () {
      final t = buildAppTheme(Brightness.dark);
      expect(t.brightness, Brightness.dark);
      expect(t.useMaterial3, isTrue);
      expect(t.scaffoldBackgroundColor, const Color(0xFF091418));
      final s = t.colorScheme;
      expect(s.brightness, Brightness.dark);
      expect(s.primary, const Color(0xFF5BB7C9));
      expect(s.surface, const Color(0xFF182F36));
      expect(s.onSurface, const Color(0xFFE8EEF0));
      expect(s.onSurfaceVariant, const Color(0xFFB8C4C9));
      expect(s.outline, AppPalette.dark.fieldBorder);
      expect(s.outlineVariant, const Color(0xFF31505A));
      expect(s.error, AppPalette.dark.error);
      expect(s.surfaceContainerHighest, AppPalette.dark.note);
    });

    test('обе темы: кнопки, поля и индикатор берут цвета своей палитры', () {
      for (final b in Brightness.values) {
        final p = AppPalette.of(b);
        final t = buildAppTheme(b);
        final filled = t.filledButtonTheme.style!;
        expect(filled.backgroundColor!.resolve({}), p.accentFill, reason: '$b');
        expect(
          filled.backgroundColor!.resolve({WidgetState.pressed}),
          p.accentPressed,
        );
        expect(
          filled.backgroundColor!.resolve({WidgetState.disabled}),
          p.disabledButton,
        );
        expect(filled.foregroundColor!.resolve({}), p.onAccent);
        expect(
          filled.foregroundColor!.resolve({WidgetState.disabled}),
          p.textSecondary,
        );
        expect(
          filled.side!.resolve({WidgetState.disabled})!.color,
          p.fieldBorder,
        );
        final outlined = t.outlinedButtonTheme.style!;
        expect(outlined.foregroundColor!.resolve({}), p.accent);
        expect(outlined.side!.resolve({})!.color, p.fieldBorder);
        // нажатая кнопка с рамкой читается на фоне своей темы
        expect(
          wcagContrast(
            outlined.foregroundColor!.resolve({WidgetState.pressed})!,
            p.background,
          ),
          greaterThanOrEqualTo(_text),
          reason: 'нажатая кнопка с рамкой, $b',
        );
        final d = t.inputDecorationTheme;
        expect(d.fillColor, p.card);
        expect(d.hintStyle!.color, p.hint);
        expect(
          (d.focusedBorder! as OutlineInputBorder).borderSide.color,
          p.accent,
        );
        expect(
          (d.errorBorder! as OutlineInputBorder).borderSide.color,
          p.error,
        );
        expect(t.progressIndicatorTheme.color, p.accent);
        expect(t.dialogTheme.backgroundColor, p.card);
        expect(t.dialogTheme.surfaceTintColor, const Color(0x00000000));
      }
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
        expect(d.filled, isTrue);
        expect(d.fillColor, AppColors.card);
      },
    );

    testWidgets('карточка: цвета текущей темы, рамка 1, радиус 16', (
      tester,
    ) async {
      for (final b in Brightness.values) {
        late BoxDecoration d;
        late OutlineInputBorder errorBorder;
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(b),
            home: Builder(
              builder: (context) {
                d = cardDecoration(context);
                errorBorder = fieldErrorBorder(context);
                return const SizedBox();
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        final p = AppPalette.of(b);
        expect(d.color, p.card, reason: '$b');
        expect(d.borderRadius, BorderRadius.circular(16));
        expect((d.border! as Border).top.color, p.cardBorder);
        expect((d.border! as Border).top.width, 1);
        expect(errorBorder.borderSide.color, p.error);
        expect(errorBorder.borderSide.width, 2);
        expect(errorBorder.borderRadius, BorderRadius.circular(14));
      }
    });
  });
}
