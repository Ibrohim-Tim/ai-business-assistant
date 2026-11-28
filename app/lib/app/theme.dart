import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Светлая палитра макета (`docs/design/DESIGN.md`). В `lib` вне этого файла и палитры графиков ею не пользуются: экраны берут цвета
/// из `context.palette` ([AppPalette]), который по яркости темы отдаёт светлую или тёмную палитру (охрана
/// `test/app/theme_colors_guard_test.dart`). Тест `theme_contrast_test.dart` держит у обеих палитр пары текст/фон не ниже 4,5:1, а
/// границы полей и неактивных кнопок не ниже 3:1.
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

  /// Жёлтый акцент бренда: в тёмной теме это цвет ярлыка и значка карточки «Требует внимания».
  static const Color brandYellow = BrandColors.yellow;
}

/// Цвета бренда (`docs/design/DESIGN.md`, «Бренд»): логотип, иконка, заставка. От темы не зависят: бирюзовый фон и жёлтая плашка
/// одинаковы в светлой и тёмной. Это не акцент интерфейса (`AppPalette.accent` другой, подобран под контраст текста).
abstract final class BrandColors {
  static const Color teal = Color(0xFF12606F);
  static const Color yellow = Color(0xFFF2B544);
  static const Color white = Color(0xFFFFFFFF);

  // Экран входа (всегда фирменный, в обеих темах одинаковый): градиент фона сверху вниз (0, 42% высоты, 100%), карточка,
  // поле, кнопка, текст. Контрасты пар держит `test/features/auth/ui/code_screen_brand_contrast_test.dart`.
  static const Color gradientTop = Color(0xFF13717F);
  static const Color gradientMid = Color(0xFF0F5E6E);
  static const Color gradientBottom = Color(0xFF08333D);

  /// Заливка карточки входа (непрозрачность 78% задаёт экран) совпадает с низом градиента.
  static const Color loginCard = gradientBottom;

  /// Текст на жёлтой кнопке.
  static const Color onYellow = Color(0xFF1B1405);

  /// Текст в белом поле кода и подсказка в нём (на белом не ниже 4,5:1).
  static const Color loginFieldText = Color(0xFF17212B);
  static const Color loginHint = Color(0xFF5F6B7A);

  /// Ошибка на карточке: коралловый светлее заданного #F2826B (на карточке над верхом градиента тот даёт 4,39:1, этот 4,64:1).
  static const Color loginError = Color(0xFFF4887A);

  /// Ячейки кода: символ на белом (15,1:1), рамка и заливка пустой ячейки (белая 50% и 10%): рамка с карточкой не ниже 3:1
  /// (4,05:1 в худшем месте градиента, тест `code_screen_brand_contrast_test.dart`).
  static const Color loginCellText = Color(0xFF0B2A33);

  // Приветствие после активации (`WelcomeScreen`; всегда фирменное, от темы не зависит): шар с сиянием и северные пятна фона.
  // Белый и жёлтый бренда берутся из [white] и [yellow], подпись из [loginLabel]. Контраст текста по пятнам держит
  // `test/features/auth/ui/welcome_contrast_test.dart`.
  static const Color welcomeOrbHighlight = Color(0xFFC6F4FA);
  static const Color welcomeOrbCyan = Color(0xFF47C9DB);
  static const Color welcomeOrbTeal = Color(0xFF12828F);
  static const Color welcomeOrbDeep = Color(0xFF0A4A57);

  /// Голубой пятен внутри шара и свечения вокруг него.
  static const Color welcomeGlowCyan = Color(0xFF78EBF5);

  /// Кольца, расходящиеся от шара.
  static const Color welcomeRing = Color(0xFFA0F0F8);

  /// Северные пятна фона: циан и мята (третье, янтарное, это [yellow]).
  static const Color welcomeAuroraCyan = Color(0xFF33C9DC);
  static const Color welcomeAuroraMint = Color(0xFF5BE0C8);

  // Карточка компании наверху «Обзора» (`OverviewHeroCard`; всегда фирменная, от темы не зависит). Фон — градиент входа, плитки —
  // тёмное стекло [heroTileFill] (белое стекло 14% на самом светлом месте градиента не дало 4,5:1 ни одному цвету, кроме белого:
  // замер в `hero_card_contrast_test.dart`); белый и жёлтый из [white] и [yellow]. Контраст пар текст/фон там же.
  static const Color heroTileFill = Color(0x59000000);
  static const Color heroTrendUp = Color(0xFF8DF0C9);
  static const Color heroTrendDown = Color(0xFFFFA89B);

  /// Полоска тревоги у плитки (внимание рисуется [yellow]).
  static const Color heroAlertStripe = Color(0xFFFF8A78);

  /// Затемнение под подтверждением «Забыли код?» (чёрный 60%) и чёрный цвет тени карточки при расцвете.
  static const Color scrim = Color(0x99000000);
  static const Color shadowBlack = Color(0xFF000000);

  /// Успех на экране кода: точки становятся зелёными (мятный, виден на тёмном бирюзовом).
  static const Color successGreen = Color(0xFF4ADE80);

  /// Свечения фона экрана приветствия: синее и оранжевое (мягкие круги на радиальном градиенте).
  static const Color glowBlue = Color(0xFF2AA9E0);
  static const Color glowOrange = Color(0xFFE9803A);
  static const Color glowTeal = Color(0xFF1AA3A8);

  /// Кромка формы при пружине (оранжевое свечение по краю); ореол тем же `glowOrange`.
  static const Color edgeRim = Color(0xFFFFA046);

  /// Неверный код: точки, подпись «Неверный код» и подсказка о попытках на экране приветствия.
  static const Color errorCoral = Color(0xFFFF9C8F);

  /// Полностью прозрачный (невидимое поле кода).
  static const Color transparent = Color(0x00000000);
  static const Color loginCellBorder = Color(0x80FFFFFF);
  static const Color loginCellFill = Color(0x1AFFFFFF);

  /// Подпись над полем, пояснение и сноска.
  static const Color loginLabel = Color(0xFFE8EEF0);
  static const Color loginMuted = Color(0xFFB8C9CF);
}

/// Палитра одной темы. Поля те же, что у [AppColors]; отдельные для тёмной темы: [accent] (текст, ссылки и значки светлее, чем
/// заливка), [accentFill] (заливка кнопок остаётся брендовой в обеих темах) и [onAccent] (текст и значки на заливке).
@immutable
class AppPalette {
  const AppPalette({
    required this.brightness,
    required this.background,
    required this.card,
    required this.cardBorder,
    required this.fieldBorder,
    required this.text,
    required this.textSecondary,
    required this.hint,
    required this.accent,
    required this.accentFill,
    required this.onAccent,
    required this.accentPressed,
    required this.accentTint,
    required this.onAccentTint,
    required this.error,
    required this.onError,
    required this.note,
    required this.noteText,
    required this.disabledButton,
    required this.alertBackground,
    required this.alertBorder,
    required this.alertText,
    required this.calmBackground,
    required this.calmBorder,
    required this.calmText,
    required this.warnText,
    required this.warnBackground,
    required this.skeletonHighlight,
    required this.skeletonHighlightAlpha,
  });

  final Brightness brightness;

  /// Фон экрана и карточка.
  final Color background;
  final Color card;
  final Color cardBorder;

  /// Рамка поля ввода и неактивных кнопок (не светлее 3:1 к фону и к карточке).
  final Color fieldBorder;

  final Color text;
  final Color textSecondary;
  final Color hint;

  /// Акцент как цвет текста, ссылок, значков и рамки в фокусе: на тёмном светлее, чем заливка.
  final Color accent;

  /// Заливка основной кнопки: на светлой теме брендовая `#0F5E6E`, на тёмной светлее (`#267F94`): к фону экрана не менее 3:1, белый текст
  /// на ней не менее 4,5:1.
  final Color accentFill;

  /// Текст и значки на [accentFill].
  final Color onAccent;
  final Color accentPressed;

  /// Подложка акцента (значок, ближайший срок) и текст на ней.
  final Color accentTint;
  final Color onAccentTint;

  final Color error;
  final Color onError;

  final Color note;
  final Color noteText;
  final Color disabledButton;

  final Color alertBackground;
  final Color alertBorder;
  final Color alertText;

  final Color calmBackground;
  final Color calmBorder;
  final Color calmText;

  final Color warnText;
  final Color warnBackground;

  /// Цвет бегущей полосы заглушки загрузки и её наибольшая непрозрачность: на светлой теме белая полоса осветляет серые блоки, на
  /// тёмной светлая полоса едва заметно подсвечивает их.
  final Color skeletonHighlight;
  final double skeletonHighlightAlpha;

  static const AppPalette light = AppPalette(
    brightness: Brightness.light,
    background: AppColors.background,
    card: AppColors.card,
    cardBorder: AppColors.cardBorder,
    fieldBorder: AppColors.fieldBorder,
    text: AppColors.text,
    textSecondary: AppColors.textSecondary,
    hint: AppColors.hint,
    accent: AppColors.accent,
    accentFill: AppColors.accent,
    onAccent: Colors.white,
    accentPressed: AppColors.accentPressed,
    accentTint: AppColors.accentTint,
    onAccentTint: AppColors.accentPressed,
    error: AppColors.error,
    onError: Colors.white,
    note: AppColors.note,
    noteText: AppColors.noteText,
    disabledButton: AppColors.disabledButton,
    alertBackground: AppColors.alertBackground,
    alertBorder: AppColors.alertBorder,
    alertText: AppColors.alertText,
    calmBackground: AppColors.calmBackground,
    calmBorder: AppColors.calmBorder,
    calmText: AppColors.calmText,
    warnText: AppColors.warnText,
    warnBackground: AppColors.warnBackground,
    skeletonHighlight: AppColors.card,
    skeletonHighlightAlpha: 0.6,
  );

  /// Тёмная палитра: бирюзово-чёрный фон и более светлая карточка с заметной рамкой, текст светлый, акцент для текста светлее, заливка кнопок светлее брендовой, карточки инсайта с
  /// тёмной заливкой и светлым текстом. Пары текст/фон держит `theme_contrast_test.dart`.
  static const AppPalette dark = AppPalette(
    brightness: Brightness.dark,
    background: Color(0xFF091418),
    card: Color(0xFF182F36),
    cardBorder: Color(0xFF31505A),
    fieldBorder: Color(0xFF7A949D),
    text: Color(0xFFE8EEF0),
    textSecondary: Color(0xFFB8C4C9),
    hint: Color(0xFF94A3A9),
    accent: Color(0xFF5BB7C9),
    accentFill: Color(0xFF267F94),
    onAccent: Colors.white,
    accentPressed: AppColors.accentPressed,
    accentTint: Color(0xFF1B4452),
    onAccentTint: Color(0xFFD7F0F5),
    error: Color(0xFFFF8F80),
    onError: Color(0xFF3B0A05),
    note: Color(0xFF21404A),
    noteText: Color(0xFFC9D3D6),
    disabledButton: Color(0xFF21404A),
    alertBackground: Color(0xFF33280C),
    alertBorder: Color(0xFF6B5420),
    alertText: AppColors.brandYellow,
    calmBackground: Color(0xFF0F2E1D),
    calmBorder: Color(0xFF24593A),
    calmText: Color(0xFF7FD79A),
    warnText: Color(0xFFF0A25C),
    warnBackground: Color(0xFF3A2814),
    skeletonHighlight: Color(0xFFE8EEF0),
    skeletonHighlightAlpha: 0.1,
  );

  /// Палитра для яркости темы.
  static AppPalette of(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;
}

/// Палитра текущей темы: так экраны берут цвета (в `lib` вне `theme.dart` и палитры графиков цветов в коде нет).
extension AppPaletteOnContext on BuildContext {
  AppPalette get palette => AppPalette.of(Theme.of(this).brightness);
}

const double cardRadius = 16;
const double controlRadius = 14;
const double screenPadding = 16;
const double cardGap = 12;

/// Карточка макета: заливка, рамка 1, радиус 16. Цвета по умолчанию — карточка и декоративная рамка палитры текущей темы.
BoxDecoration cardDecoration(
  BuildContext context, {
  Color? color,
  Color? borderColor,
}) {
  final palette = context.palette;
  return BoxDecoration(
    color: color ?? palette.card,
    borderRadius: BorderRadius.circular(cardRadius),
    border: Border.all(color: borderColor ?? palette.cardBorder),
  );
}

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

ColorScheme _colorScheme(AppPalette p) => ColorScheme(
  brightness: p.brightness,
  primary: p.accent,
  onPrimary: p.brightness == Brightness.dark ? p.background : p.onAccent,
  primaryContainer: p.accentTint,
  onPrimaryContainer: p.onAccentTint,
  secondary: p.accent,
  onSecondary: p.brightness == Brightness.dark ? p.background : p.onAccent,
  secondaryContainer: p.note,
  onSecondaryContainer: p.noteText,
  error: p.error,
  onError: p.onError,
  surface: p.card,
  onSurface: p.text,
  onSurfaceVariant: p.textSecondary,
  surfaceContainerHighest: p.note,
  outline: p.fieldBorder,
  outlineVariant: p.cardBorder,
);

OutlineInputBorder _fieldBorder(Color color, double width) =>
    OutlineInputBorder(
      borderRadius: BorderRadius.circular(controlRadius),
      borderSide: BorderSide(color: color, width: width),
    );

/// Красная рамка поля с ошибкой (толщина 2): для поля кода, у которого текст ошибки лежит вне поля.
OutlineInputBorder fieldErrorBorder(BuildContext context) =>
    _fieldBorder(context.palette.error, 2);

/// Системные панели по яркости темы: значки статус-бара светлые на тёмной теме и тёмные на светлой, панель навигации (Android)
/// цвета нижней панели приложения. На iOS `statusBarBrightness` — яркость самого экрана (тёмная тема: светлые значки).
SystemUiOverlayStyle systemUiStyleFor(Brightness brightness) {
  final p = AppPalette.of(brightness);
  final icons = brightness == Brightness.dark
      ? Brightness.light
      : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: p.background,
    statusBarIconBrightness: icons,
    statusBarBrightness: brightness,
    systemNavigationBarColor: p.card,
    systemNavigationBarIconBrightness: icons,
    systemNavigationBarDividerColor: p.cardBorder,
  );
}

/// Тема приложения: цвета и размеры из макета; светлая по умолчанию, тёмная — `buildAppTheme(Brightness.dark)`. Какую показывать,
/// решает система (`themeMode: ThemeMode.system`), переключателя в приложении нет.
ThemeData buildAppTheme([Brightness brightness = Brightness.light]) {
  final p = AppPalette.of(brightness);
  final scheme = _colorScheme(p);
  final textTheme = _textTheme();
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(controlRadius),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.background,
    canvasColor: p.background,
    dividerColor: p.cardBorder,
    textTheme: textTheme,
    dialogTheme: DialogThemeData(
      backgroundColor: p.card,
      surfaceTintColor: Colors.transparent,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.card,
      hintStyle: TextStyle(color: p.hint),
      border: _fieldBorder(p.fieldBorder, 1.5),
      enabledBorder: _fieldBorder(p.fieldBorder, 1.5),
      disabledBorder: _fieldBorder(p.fieldBorder, 1.5),
      focusedBorder: _fieldBorder(p.accent, 2),
      errorBorder: _fieldBorder(p.error, 2),
      focusedErrorBorder: _fieldBorder(p.error, 2),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(64, 52)),
        shape: WidgetStatePropertyAll(buttonShape),
        textStyle: WidgetStatePropertyAll(textTheme.labelLarge),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? p.disabledButton
              : states.contains(WidgetState.pressed)
              ? p.accentPressed
              : p.accentFill,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? p.textSecondary
              : p.onAccent,
        ),
        // Граница неактивной кнопки не светлее 3:1: заливка почти сливается с фоном экрана.
        side: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? BorderSide(color: p.fieldBorder)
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
              ? p.textSecondary
              : states.contains(WidgetState.pressed)
              ? (p.brightness == Brightness.dark ? p.text : p.accentPressed)
              : p.accent,
        ),
        side: WidgetStatePropertyAll(
          BorderSide(color: p.fieldBorder, width: 1.5),
        ),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.accent),
  );
}
