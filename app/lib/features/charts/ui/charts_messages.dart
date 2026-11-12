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
