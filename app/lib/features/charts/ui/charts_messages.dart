import '../../../core/format/calendar_date.dart';
import '../../../app/money_loader.dart' show moneyLoaderLabel;
import '../../../core/format/money.dart';
import '../../debts/ui/debts_messages.dart' show bucketLabel;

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

/// Строка внизу подробностей расходов: переход на экран «Расходы» (статьи, поставщики, платежи без категории).
const String expensesScreenLinkLabel = 'Статьи, поставщики и платежи';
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

/// Подпись загрузки карточки и подробностей: та же, что у индикатора (его и читает VoiceOver).
const String loadingLabel = moneyLoaderLabel;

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

/// Корзины возраста счетов (те же, что на экране «Долги»): карточка «Кто должен» и экран «Долги» называют их одинаково.
const Set<String> ageBucketKeys = {
  '0_30',
  '31_60',
  '61_90',
  '91_180',
  '181_365',
  '365_plus',
  'no_date',
};

String agingBucketLabel(String key) =>
    ageBucketKeys.contains(key) ? bucketLabel(key) : _overdueBucketLabel(key);

String _overdueBucketLabel(String key) => switch (key) {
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
/// Подсказка в строке над графиком, пока точка не выбрана.
const String chartSelectHint = 'Коснитесь графика, чтобы увидеть значение';

/// Пометка выбранной точки неполного месяца.
const String partialPointNote = 'данные не за весь месяц';

const String axisNotZeroNote = 'Шкала не с нуля';

// ---- детали (макеты 2–5)

const String backToChartsLabel = 'Назад к графикам';
const String backToOverviewLabel = 'Назад к обзору';
const String openDetailHint = 'Открыть подробности';

// ---- список должников корзины («Кто должен» → строка корзины)

/// Подсказка для чтения с экрана у строки корзины, ведущей в список должников.
const String openListHint = 'Открыть список';

/// Кнопка «назад» со списка должников: на «Кто должен» (видимая подпись — название экрана, для чтения с экрана — с глаголом).
const String backToReceivablesLabel = 'Назад к «Кто должен»';

const String debtorsListTitle = 'Должники';
const String debtorsCountLabel = 'Должников';
const String debtsCountLabel = 'Долгов';
const String debtorDueNotSet = 'Срок оплаты не указан';

String _ruCount(int n, String one, String few, String many) {
  final lastTwo = n % 100, last = n % 10;
  final word = (last == 1 && lastTwo != 11)
      ? one
      : (last >= 2 && last <= 4 && (lastTwo < 12 || lastTwo > 14))
      ? few
      : many;
  return '$n\u00A0$word';
}

/// «просрочено 18 дней»: число дней просрочки с правильной формой («1 день», «2 дня», «5 дней», «21 день»).
String debtorDaysText(int days) => _ruCount(days, 'день', 'дня', 'дней');

/// «4 должника»: число должников с формой слова.
String debtorsCountText(int n) =>
    _ruCount(n, 'должник', 'должника', 'должников');

/// Строка «Ещё 4 должника на сумму 120 000 ₽» после первых двадцати.
String debtorsMoreText(int count, int amountKopecks) =>
    'Ещё ${debtorsCountText(count)} на сумму ${formatKopecks(amountKopecks)}';

/// Дата срока для строки должника: «6 октября 2026». Неразрывный пробел только внутри «6 октября», перед годом обычный: на
/// крупном шрифте строка переносится перед годом, а не рвёт дату посреди слова (та же мысль, что у `LongDateBreakable` сервера).
String debtorDate(CalendarDate date) => formatLongDateBreakable(date);

/// Строка срока должника: «Срок: 6 октября 2026»; у корзины без срока — «Срок оплаты не указан».
String debtorDueText(CalendarDate? due) =>
    due == null ? debtorDueNotSet : 'Срок: ${debtorDate(due)}';

/// Строка просрочки; пусто, если долг не просрочен или просрочку посчитать нельзя.
String? debtorOverdueText(int? days) =>
    days == null || days <= 0 ? null : 'Просрочено: ${debtorDaysText(days)}';

/// Одна фраза для чтения вслух на строку должника. Имя полное, даже когда на экране оно обрезано многоточием.
String debtorSpeechText(
  String name,
  int amountKopecks,
  CalendarDate? due,
  int? days,
) {
  final parts = [
    name,
    formatKopecks(amountKopecks),
    if (due == null) 'срок оплаты не указан' else 'срок ${debtorDate(due)}',
    if (days != null && days > 0) 'просрочено ${debtorDaysText(days)}',
  ];
  return parts.join(', ');
}

const String balanceChartTitle = 'Остаток на конец месяца';

/// Заголовок карточки с изъятиями из кассы на экране «Остаток» (показывается, только если сервер прислал `withdrawals_note`).
const String withdrawalsCardTitle = 'Изъято из кассы';
const String profitChartTitle = 'Прибыль по месяцам';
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

// ---- строка со значением выбранной точки (над графиком)

/// «Август 2026»: название месяца с заглавной.
String monthTitle(String key) {
  final text = monthYearText(key);
  return text.substring(0, 1).toUpperCase() + text.substring(1);
}

/// Строка выбранного месяца: «Август 2026: 1 482 300 ₽»; у неполного месяца пометка: «Сентябрь 2026 (данные не за весь месяц): …».
String monthPointText(String key, String body, {required bool partial}) =>
    '${monthTitle(key)}${partial ? ' ($partialPointNote)' : ''}: $body';

/// Остаток выбранного месяца; без значения «нет данных». Сумма точная, минус настоящий.
String balancePointBody(int? kopecks) =>
    kopecks == null ? noDataValue : formatKopecks(kopecks);

String profitPointBody(int? kopecks) =>
    kopecks == null ? noDataValue : 'прибыль ${formatKopecks(kopecks)}';

String incomeExpensePointBody(int? income, int? expense) =>
    income == null || expense == null
    ? noDataValue
    : '${incomeLegend.toLowerCase()} ${formatKopecks(income)}, ${expenseLegend.toLowerCase()} ${formatKopecks(expense)}';

const String weekUnknownShort = 'есть срок без известной суммы';

/// Строка выбранной недели платежей: «29 сентября — 5 октября: 380 000 ₽» (+ «, есть срок без известной суммы»).
String weekPointText(
  CalendarDate from,
  CalendarDate to,
  int amountKopecks, {
  required bool hasUnknown,
}) =>
    '${formatDayMonth(from)} — ${formatDayMonth(to)}: ${formatKopecks(amountKopecks)}${hasUnknown ? ', $weekUnknownShort' : ''}';
