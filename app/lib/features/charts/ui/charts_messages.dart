import '../../../core/format/calendar_date.dart';

// Тексты раздела «Графики». Слова макета (`docs/design/screens/1_grafiki_glavnaya.png`, `5_platezhi.png`) не меняются;
// строки под графиками (`summary_text`) и озвучка (`speech_text`) приходят с сервера и здесь не пишутся. Каждая фраза,
// которой нет в макете, перечислена в тесте `charts_messages_test.dart`.

const String chartsTitle = 'Графики';

/// «Данные на 29 сентября 2026».
String chartsAsOfText(CalendarDate asOf) => 'Данные на ${formatLongDate(asOf)}';

const String balanceCardTitle = 'Деньги на счёте';
const String incomeExpensesCardTitle = 'Доходы и расходы по месяцам';
const String profitCardTitle = 'Прибыль';
const String expensesCardTitle = 'Расходы по статьям';
const String receivablesCardTitle = 'Кто должен';
const String paymentsCardTitle = 'Платежи на 30 дней';

const String incomeLegend = 'Доходы';
const String expenseLegend = 'Расходы';

/// Подписи переключателя периода (макет): «3 мес», «6 мес», «12 мес».
String monthsChoiceLabel(int months) => '$months мес';

/// Фразы вне макета: пояснение контура неполного месяца и пояснение списка вместо графика.
const String partialMonthNote = 'Неполный месяц показан контуром.';
const String unknownAmountNote =
    'Пунктир с вопросом: срок есть, сумма пока неизвестна.';
const String loadingLabel = 'Загрузка';

/// Строка единиц под заголовком столбцов: «млн ₽, Мар — Сен».
String unitRangeText(String unit, String firstLabel, String lastLabel) =>
    firstLabel == lastLabel ? unit : '$unit, $firstLabel — $lastLabel';

/// Платежи: единицы и правило недели (макет).
String paymentsUnitText(String unit) =>
    '$unit по неделям, неделя считается с указанной даты';

/// Подпись недели оси: «29.09», «6.10».
String weekAxisLabel(CalendarDate from) =>
    '${from.day}.${from.month.toString().padLeft(2, '0')}';

const String agingCurrent = 'Не просрочено';
const String agingOverdue30 = 'Просрочка до 30 дней';
const String agingOverdue60 = 'Просрочка от 31 до 60 дней';
const String agingOverdue60Plus = 'Просрочка больше 60 дней';
const String agingNoDueDate = 'Срок не указан';
const String agingUnknown = 'Возраст не определён';
const String agingOther = 'Прочее';

String agingBucketLabel(String key) => switch (key) {
  'current' => agingCurrent,
  'overdue_1_30' => agingOverdue30,
  'overdue_31_60' => agingOverdue60,
  'overdue_60_plus' => agingOverdue60Plus,
  'no_due_date' => agingNoDueDate,
  'unknown' => agingUnknown,
  _ => agingOther,
};

/// Название месяца с годом в именительном падеже по ключу «ГГГГ-ММ»: «сентябрь 2026».
String monthYearText(String key) {
  final year = int.parse(key.substring(0, 4));
  final month = int.parse(key.substring(5, 7));
  return '${monthNominative(month)} $year';
}

const String partialSuffix = ' (неполный)';
const String weekUnknownAmount = 'Есть срок без известной суммы.';

const String noDataValue = 'Нет данных';
const String otherCategoriesName = 'Остальные статьи';

/// Пометка у единицы оси, когда шкала линии начинается не с нуля (усечённая ось: спад или рост выглядят круче, чем они есть).
const String axisNotZeroNote = 'Шкала не с нуля';

// ---- детали (макеты 2–5)

const String backToChartsLabel = 'Назад к графикам';
const String openDetailHint = 'Открыть подробности';

const String balanceChartTitle = 'Остаток на конец месяца';
const String valuesByMonthTitle = 'Значения по месяцам';

const String expensesTotalLabel = 'Всего';
const String expensesCategoriesTitle = 'Статьи расходов';
const String expensesPreviousLabel = 'Прошлый период';
const String expensesWasLabel = 'Было';
const String expensesChangeLabel = 'Изменение';
const String expensesShareLabel = 'Доля';
const String expensesComparisonTitle = 'Сравнение';

String expensesOtherCount(int count) => 'Статей: $count';

const String receivablesTotalLabel = 'Всего должны';
const String receivablesByAgeTitle = 'По возрасту долга';
const String receivablesOverdueLabel = 'Просрочено всего';

const String paymentsKnownLabel = 'Известные платежи';
const String paymentsByWeekTitle = 'По неделям';
const String paymentsSeparateTitle = 'Не входит в столбцы';
const String paymentsOverdueLabel = 'Просрочено';
const String paymentsUndatedLabel = 'Без срока';
const String paymentsUnknownCountLabel = 'Срок без суммы';

String paymentsWindowText(CalendarDate from, CalendarDate to) =>
    'С ${formatLongDate(from)} по ${formatLongDate(to)}';

/// Подпись количества записей в скобках после суммы: «3 шт.».
String countText(int count) => '$count шт.';

/// Ключ предыдущего месяца: «2026-09» → «2026-08», «2026-01» → «2025-12».
String previousMonthKey(String key) {
  final year = int.parse(key.substring(0, 4));
  final month = int.parse(key.substring(5, 7));
  final y = month == 1 ? year - 1 : year;
  final m = month == 1 ? 12 : month - 1;
  return '$y-${m.toString().padLeft(2, '0')}';
}

/// Подпись переключателя месяца: «Август 2026» и для незаконченного месяца «Сентябрь 2026, 1–29».
String expensesMonthChoiceLabel(
  String key, {
  CalendarDate? from,
  CalendarDate? to,
  bool partial = false,
}) {
  final name = monthYearText(key);
  final capital = name.substring(0, 1).toUpperCase() + name.substring(1);
  if (!partial || from == null || to == null) return capital;
  return '$capital, ${from.day}–${to.day}';
}
