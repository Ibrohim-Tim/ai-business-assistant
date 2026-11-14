import 'package:flutter/painting.dart';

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
  };

  /// Столбцы «Платежи на 30 дней».
  static const Color payment = AppColors.accent;

  /// Цвет статьи по номеру (с запасом: дальше последнего берётся последний оттенок).
  static Color category(int index, {required bool other}) => other
      ? otherCategory
      : categories[index < categories.length ? index : categories.length - 1];
}
