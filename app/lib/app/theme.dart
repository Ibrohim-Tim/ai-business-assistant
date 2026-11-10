import 'package:flutter/material.dart';

/// Палитра макета (`docs/design/DESIGN.md`). Все цвета приложения берутся отсюда или из [ColorScheme] темы, которая
/// собрана из них; тест `theme_contrast_test.dart` держит пары текст/фон не ниже 4,5:1, а границы полей и неактивных
/// кнопок не ниже 3:1.
abstract final class AppColors {
  // Экран и карточки.
  static const Color background = Color(0xFFF6F5F0);
  static const Color card = Color(0xFFFFFFFF);

  /// Рамка карточки: декоративная (карточку от фона отличает ещё и заливка, а содержимое подписано).
  static const Color cardBorder = Color(0xFFE3E0D6);

  /// Рамка поля ввода и неактивных кнопок: не светлее 3:1.
  static const Color fieldBorder = Color(0xFF7C828C);

  // Текст.
  static const Color text = Color(0xFF17212B);
  static const Color textSecondary = Color(0xFF596270);
  static const Color hint = Color(0xFF6B7380);

  // Акцент.
  static const Color accent = Color(0xFF0F5E6E);
  static const Color accentPressed = Color(0xFF0A4350);
  static const Color accentTint = Color(0xFFE3F0F2);

  static const Color error = Color(0xFFA32A1C);

  /// Плашка-пояснение, заглушка загрузки, значок «нет связи».
  static const Color note = Color(0xFFECEAE0);
  static const Color noteText = Color(0xFF3C4450);

  /// Неактивная кнопка.
  static const Color disabledButton = Color(0xFFE3E0D6);

  // Карточка «Требует внимания».
  static const Color alertBackground = Color(0xFFFFF4D6);
  static const Color alertBorder = Color(0xFFE8D08A);
  static const Color alertText = Color(0xFF6B4200);

  // Карточка «Всё в порядке».
  static const Color calmBackground = Color(0xFFE6F4EA);
  static const Color calmBorder = Color(0xFFB9DCC3);
  static const Color calmText = Color(0xFF0B5D1E);

  /// Предупреждающий значок и снижение остатка: текст на светлом.
  static const Color warnText = Color(0xFF8A4106);
  static const Color warnBackground = Color(0xFFFDF0DC);
}

const double cardRadius = 16;
const double controlRadius = 14;
const double screenPadding = 16;
const double cardGap = 12;

/// Карточка макета: заливка, рамка 1, радиус 16. Цвета по умолчанию — белая карточка с декоративной рамкой.
BoxDecoration cardDecoration({
  Color color = AppColors.card,
  Color borderColor = AppColors.cardBorder,
}) => BoxDecoration(
  color: color,
  borderRadius: BorderRadius.circular(cardRadius),
  border: Border.all(color: borderColor),
);

/// Стили макета, которых нет в [TextTheme]: подзаголовок 14/20 и пояснение под значением, оба второстепенным цветом.
extension AppTextStyles on ThemeData {
  TextStyle get subtitle => textTheme.bodyMedium!.copyWith(
    fontSize: 14,
    height: 20 / 14,
    color: colorScheme.onSurfaceVariant,
  );
}

/// Размеры текста макета (шрифт системный: SF на iOS, Roboto на Android; Inter не подключён). Строка задана долей
/// размера, поэтому при крупном шрифте межстрочный интервал растёт вместе с текстом.
TextStyle _style(double size, double line, FontWeight weight) =>
    TextStyle(fontSize: size, height: line / size, fontWeight: weight);

TextTheme _textTheme() => TextTheme(
  // Остаток на «Обзоре» 32/40.
  displaySmall: _style(32, 40, FontWeight.w700),
  // Заголовок экрана 28/34, на входе 26/32, на экранах «заблокировано» и «нет связи» 24/30.
  headlineLarge: _style(28, 34, FontWeight.w700),
  headlineMedium: _style(26, 32, FontWeight.w700),
  headlineSmall: _style(24, 30, FontWeight.w700),
  // Заголовок блока 15/20 полужирный; заголовок карточки 13/18; ярлык карточки инсайта 13/18 полужирный.
  titleLarge: _style(20, 26, FontWeight.w700),
  titleMedium: _style(15, 20, FontWeight.w600),
  titleSmall: _style(13, 18, FontWeight.w500),
  // Текст инсайта 16/23, основной 15/21, пояснения 14/20 и 13/19.
  bodyLarge: _style(16, 23, FontWeight.w400),
  bodyMedium: _style(15, 21, FontWeight.w400),
  bodySmall: _style(13, 19, FontWeight.w400),
  labelLarge: _style(16, 22, FontWeight.w600),
  labelMedium: _style(14, 20, FontWeight.w600),
);

ColorScheme _colorScheme() => const ColorScheme(
  brightness: Brightness.light,
  primary: AppColors.accent,
  onPrimary: Colors.white,
  primaryContainer: AppColors.accentTint,
  onPrimaryContainer: AppColors.accentPressed,
  secondary: AppColors.accent,
  onSecondary: Colors.white,
  secondaryContainer: AppColors.note,
  onSecondaryContainer: AppColors.noteText,
  error: AppColors.error,
  onError: Colors.white,
  surface: AppColors.card,
  onSurface: AppColors.text,
  onSurfaceVariant: AppColors.textSecondary,
  surfaceContainerHighest: AppColors.note,
  outline: AppColors.fieldBorder,
  outlineVariant: AppColors.cardBorder,
);

OutlineInputBorder _fieldBorder(Color color, double width) =>
    OutlineInputBorder(
      borderRadius: BorderRadius.circular(controlRadius),
      borderSide: BorderSide(color: color, width: width),
    );

/// Красная рамка поля с ошибкой (толщина 2): для поля кода, у которого текст ошибки лежит вне поля.
final OutlineInputBorder fieldErrorBorder = _fieldBorder(AppColors.error, 2);

/// Тема приложения: светлая, цвета и размеры из макета; тёмной темы нет.
ThemeData buildAppTheme() {
  final scheme = _colorScheme();
  final textTheme = _textTheme();
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(controlRadius),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.background,
    textTheme: textTheme,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.card,
      hintStyle: const TextStyle(color: AppColors.hint),
      border: _fieldBorder(AppColors.fieldBorder, 1.5),
      enabledBorder: _fieldBorder(AppColors.fieldBorder, 1.5),
      disabledBorder: _fieldBorder(AppColors.fieldBorder, 1.5),
      focusedBorder: _fieldBorder(AppColors.accent, 2),
      errorBorder: _fieldBorder(AppColors.error, 2),
      focusedErrorBorder: _fieldBorder(AppColors.error, 2),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(64, 52)),
        shape: WidgetStatePropertyAll(buttonShape),
        textStyle: WidgetStatePropertyAll(textTheme.labelLarge),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? AppColors.disabledButton
              : states.contains(WidgetState.pressed)
              ? AppColors.accentPressed
              : AppColors.accent,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? AppColors.textSecondary
              : Colors.white,
        ),
        // Граница неактивной кнопки не светлее 3:1: заливка #E3E0D6 на фоне #F6F5F0 почти не видна.
        side: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? const BorderSide(color: AppColors.fieldBorder)
              : BorderSide.none,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(64, 44)),
        shape: WidgetStatePropertyAll(buttonShape),
        textStyle: WidgetStatePropertyAll(textTheme.labelMedium),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? AppColors.textSecondary
              : states.contains(WidgetState.pressed)
              ? AppColors.accentPressed
              : AppColors.accent,
        ),
        side: const WidgetStatePropertyAll(
          BorderSide(color: AppColors.fieldBorder, width: 1.5),
        ),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.accent,
    ),
  );
}
