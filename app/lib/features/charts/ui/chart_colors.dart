import 'package:flutter/material.dart';

import '../../../app/theme.dart';

/// Цвета графиков по `docs/design/DESIGN.md`. Каждый элемент графика не светлее 3:1 на белом (проверяет тест) либо
/// обведён рамкой [outline]; смысл не держится на одном цвете: рядом подписи, легенда, положение и контур.
abstract final class ChartColors {
  /// Линия остатка и прибыли.
  static const Color line = AppColors.accent;

  /// Доходы.
  static const Color income = Color(0xFF1F4E8C);

  /// Расходы.
  static const Color expense = Color(0xFFC25E0A);

  /// Тонкая рамка светлых сегментов и контур неполного месяца, неизвестной суммы.
  static const Color outline = AppColors.textSecondary;

  /// Подписи осей.
  static const Color axisText = AppColors.textSecondary;

  /// Заливка места выбранной группы столбцов (декоративная: выбор виден ещё и по строке со значением).
  static const Color selection = Color(0xFFE3F0F2);

  /// Сетка (декоративная).
  static const Color grid = AppColors.cardBorder;

  /// Статьи расходов от самой крупной к мелким (бирюзовые оттенки); свёртка «Остальные статьи» — [otherCategory].
  static const List<Color> categories = [
    Color(0xFF0F5E6E),
    Color(0xFF2B7F8E),
    Color(0xFF5AA3B0),
    Color(0xFF8FC3CC),
    Color(0xFFBCDCE2),
    Color(0xFFD8EAED),
  ];
  static const Color otherCategory = Color(0xFFD9D6CA);

  /// Корзины возраста дебиторки (по ключу корзины сервера).
  static const Map<String, Color> aging = {
    'current': Color(0xFFE3F0F2),
    'overdue_1_30': Color(0xFFF3D9B1),
    'overdue_31_60': Color(0xFFE8A64F),
    'overdue_60_plus': Color(0xFF8F3F05),
    'no_due_date': Color(0xFFECEAE0),
    'unknown': Color(0xFFD9D6CA),
    // Возраст счетов («Долги»): чем старше, тем темнее и теплее.
    '0_30': Color(0xFFDCEBEE),
    '31_60': Color(0xFFF6E3C1),
    '61_90': Color(0xFFEDC17A),
    '91_180': Color(0xFFD98C2F),
    '181_365': Color(0xFFB2560F),
    '365_plus': Color(0xFF6E2D03),
    'no_date': Color(0xFFE7E4D8),
  };

  /// Сценарии прогноза остатка: оптимистичный (синий), ожидаемый (зелёный), осторожный (янтарный). Различаются ещё штрихом линии,
  /// подписями и легендой: цвет не единственный признак.
  static const Color scenarioHigh = Color(0xFF1F4E8C);
  static const Color scenarioMid = Color(0xFF1B7A4B);
  static const Color scenarioLow = Color(0xFFB45F06);

  /// Столбцы «Платежи на 30 дней».
  static const Color payment = AppColors.accent;

  /// Цвет статьи по номеру (с запасом: дальше последнего берётся последний оттенок).
  static Color category(int index, {required bool other}) => other
      ? otherCategory
      : categories[index < categories.length ? index : categories.length - 1];
}

/// Палитра графиков одной темы. Светлая — это [ChartColors]; тёмная подобрана под карточку `#13262C`: линии и столбцы светлее, чем на
/// светлой теме, у статей и корзин долга порядок яркости обратный (крупная статья и самый старый долг ярче всех), а рамка
/// [outline] светлая. Тот же закон: каждая линия и столбец не темнее 3:1 на карточке (проверяет тест), у слабых сегментов тонкая
/// рамка, смысл не держится на одном цвете.
@immutable
class ChartPalette {
  const ChartPalette({
    required this.line,
    required this.income,
    required this.expense,
    required this.outline,
    required this.axisText,
    required this.selection,
    required this.grid,
    required this.marker,
    required this.categories,
    required this.otherCategory,
    required this.aging,
    required this.payment,
    required this.scenarioHigh,
    required this.scenarioMid,
    required this.scenarioLow,
    required this.lineWidth,
    required this.segmentGap,
  });

  final Color line;
  final Color income;
  final Color expense;
  final Color outline;
  final Color axisText;
  final Color selection;
  final Color grid;

  /// Заливка пустой середины точки неполного месяца и неполного столбца: цвет карточки, на которой лежит график.
  final Color marker;
  final List<Color> categories;
  final Color otherCategory;
  final Map<String, Color> aging;
  final Color payment;

  /// Линии сценариев прогноза остатка: оптимистичный, ожидаемый, осторожный.
  final Color scenarioHigh;
  final Color scenarioMid;
  final Color scenarioLow;

  /// Толщина линии остатка и прибыли: на тёмной теме на 0,5 pt толще.
  final double lineWidth;

  /// Зазор между сегментами составной полосы цветом карточки: на светлой теме нет (сегменты различает рамка и цвет), на тёмной 2 pt.
  final double segmentGap;

  static const ChartPalette light = ChartPalette(
    line: ChartColors.line,
    income: ChartColors.income,
    expense: ChartColors.expense,
    outline: ChartColors.outline,
    axisText: ChartColors.axisText,
    selection: ChartColors.selection,
    grid: ChartColors.grid,
    marker: AppColors.card,
    categories: ChartColors.categories,
    otherCategory: ChartColors.otherCategory,
    aging: ChartColors.aging,
    payment: ChartColors.payment,
    scenarioHigh: ChartColors.scenarioHigh,
    scenarioMid: ChartColors.scenarioMid,
    scenarioLow: ChartColors.scenarioLow,
    lineWidth: 2.5,
    segmentGap: 0,
  );

  static const ChartPalette dark = ChartPalette(
    line: Color(0xFF5BB7C9),
    income: Color(0xFF5FD0B0),
    expense: Color(0xFFEC7F3A),
    outline: Color(0xFFAEBCC2),
    axisText: Color(0xFFAEBCC2),
    selection: Color(0xFF1F3C46),
    grid: Color(0xFF355660),
    marker: Color(0xFF182F36),
    // Статьи расходов: разные оттенки, а не один ряд (бирюзовый, янтарный, коралловый, лавандовый, зелёный, серо-голубой); номер статьи даёт
    // цвет и на светлой теме, там тот же порядок номеров.
    categories: [
      Color(0xFF5BB7C9),
      Color(0xFFF2B544),
      Color(0xFFF2826B),
      Color(0xFFB39DDB),
      Color(0xFF7BCB8F),
      Color(0xFF8FA8C0),
    ],
    otherCategory: Color(0xFF7C8B91),
    // Возраст долга: «не просрочено» нейтральное серо-голубое, просрочка в тёплой гамме и чем старше, тем краснее.
    aging: {
      'current': Color(0xFF6C98A5),
      'overdue_1_30': Color(0xFFF2B544),
      'overdue_31_60': Color(0xFFF2826B),
      'overdue_60_plus': Color(0xFFFF5A36),
      'no_due_date': Color(0xFF8FA8C0),
      'unknown': Color(0xFF7C8B91),
      '0_30': Color(0xFF78A3AF),
      '31_60': Color(0xFFF5C264),
      '61_90': Color(0xFFF2A55A),
      '91_180': Color(0xFFF28B6F),
      '181_365': Color(0xFFFF6A47),
      '365_plus': Color(0xFFFF4A24),
      'no_date': Color(0xFF94ABC1),
    },
    payment: Color(0xFF5BB7C9),
    scenarioHigh: Color(0xFF6FA8F0),
    scenarioMid: Color(0xFF5FD0B0),
    scenarioLow: Color(0xFFF2B544),
    lineWidth: 3.0,
    segmentGap: 2,
  );

  static ChartPalette of(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  /// Цвет статьи по номеру (с запасом: дальше последнего берётся последний оттенок).
  Color category(int index, {required bool other}) => other
      ? otherCategory
      : categories[index < categories.length ? index : categories.length - 1];
}

/// Палитра графиков текущей темы.
extension ChartPaletteOnContext on BuildContext {
  ChartPalette get chartColors => ChartPalette.of(Theme.of(this).brightness);
}
