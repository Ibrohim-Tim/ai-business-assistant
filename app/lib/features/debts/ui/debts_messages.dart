import '../../../core/format/calendar_date.dart';
import '../../../core/format/money.dart';
import '../data/debts_models.dart';

// Тексты экрана «Долги». Суммы и дни приходят с сервера числами, текст собирается здесь; советов нет.

const String debtsTitle = 'Долги';
const String sideCustomersLabel = 'Мне должны';
const String sideSuppliersLabel = 'Я должен';
const String debtsNoDataYet = 'Данных пока нет';
const String debtsEmpty = 'Долгов нет';
const String debtsNothingFound = 'Ничего не найдено';
const String debtsNothingFoundHint =
    'Попробуйте другое слово или сбросьте фильтры.';
const String debtsSearchHint = 'Поиск';
const String debtsSearchLabel = 'Поиск контрагента';
const String debtsSearchClear = 'Очистить поиск';
const String debtsFiltersButton = 'Сортировка и фильтры';
const String debtsAgingTitle = 'Возраст счетов';
const String debtsListTitle = 'Контрагенты';
const String debtsMoreRetry = 'Не удалось загрузить. Повторить';
const String debtsAssumedChange = 'Изменить';
const String debtsBackMore = 'Ещё';
const String debtsBackMoreSemantics = 'Назад к разделу «Ещё»';
const String debtsBackOverview = 'Обзор';
const String debtsBackOverviewSemantics = 'Назад на «Обзор»';
const String debtsBackCharts = 'Графики';
const String debtsBackChartsSemantics = 'Назад к графикам';

String sideLabel(DebtSide side) => switch (side) {
  DebtSide.customers => sideCustomersLabel,
  DebtSide.suppliers => sideSuppliersLabel,
};

/// «1 день», «2 дня», «5 дней», «21 день».
String daysText(int n) {
  final mod100 = n.abs() % 100;
  final mod10 = n.abs() % 10;
  final word = (mod100 >= 11 && mod100 <= 14)
      ? 'дней'
      : mod10 == 1
      ? 'день'
      : (mod10 >= 2 && mod10 <= 4)
      ? 'дня'
      : 'дней';
  return '$n $word';
}

String counterpartiesText(int n) {
  final mod100 = n % 100;
  final mod10 = n % 10;
  final word = (mod100 >= 11 && mod100 <= 14)
      ? 'контрагентов'
      : mod10 == 1
      ? 'контрагент'
      : (mod10 >= 2 && mod10 <= 4)
      ? 'контрагента'
      : 'контрагентов';
  return '$n $word';
}

String bucketLabel(String key) => switch (key) {
  '0_30' => '0–30 дней',
  '31_60' => '31–60 дней',
  '61_90' => '61–90 дней',
  '91_180' => '91–180 дней',
  '181_365' => '181–365 дней',
  '365_plus' => 'Старше года',
  'no_date' => 'Без даты',
  _ => 'Другое',
};

String summaryLine(DebtsOverview o) =>
    '${counterpartiesText(o.counterpartyCount)}'
    '${o.overdueCount > 0 ? ', просрочено на ${formatKopecks(o.overdueKopecks)} у ${o.overdueCount}' : ', просрочки нет'}';

String assumedNote(int termDays) =>
    'Срок оплаты по договору неизвестен, считаем ${daysText(termDays)}.';

String moreText(int n) => 'Ещё ${counterpartiesText(n)}';

String advancesLine(int amountKopecks, int count) =>
    'Авансы поставщикам: ${formatKopecks(amountKopecks)} (${counterpartiesText(count)}), в сумму долга не входят.';

/// Строка контрагента одним предложением (подпись для диктора и вторая строка карточки).
String itemSpeech(DebtItem i) {
  final parts = [
    i.counterparty,
    formatKopecks(i.amountKopecks),
    if (i.overdue) 'просрочено на ${daysText(i.daysOverdue)}',
    if (i.oldestAgeDays != null)
      'самый старый счёт ${daysText(i.oldestAgeDays!)}',
  ];
  return parts.join(', ');
}

String overdueChip(int days) => 'просрочено на ${daysText(days)}';

String oldestLine(int days) => 'самый старый счёт ${daysText(days)}';

// Карточка контрагента.
const String cardTermTitle = 'Срок оплаты';
const String cardTermChange = 'Изменить срок';
const String cardTermSheetTitle = 'Срок оплаты для контрагента';
const String cardTermReset = 'Как у всех';
const String cardHistoryTitle = 'Динамика долга по месяцам';
const String cardNoHistory = 'Данных по месяцам нет';
const String cardDocumentsTitle = 'Документы';
const String cardFifoNote =
    'Оплаты гасят самые старые документы первыми (FIFO).';
const String cardSaveFailed = 'Не удалось сохранить срок. Повторите.';
const String cardNotOverdue = 'не просрочено';
const List<int> termPresets = [0, 7, 14, 30, 45, 60, 90, 120];

String termLine(DebtCard c) {
  switch (c.termSource) {
    case TermSource.counterparty:
      return '${daysText(c.termDays ?? 0)}, для этого контрагента';
    case TermSource.client:
      return '${daysText(c.termDays ?? c.clientTermDays)}, как у всех';
    case TermSource.contract:
      return 'по договору';
  }
}

String documentSpeech(DebtDocument d) {
  final parts = [
    d.documentDate == null ? 'без даты' : formatLongDate(d.documentDate!),
    formatKopecks(d.amountKopecks),
    if (d.dueDate != null) 'срок ${formatLongDate(d.dueDate!)}',
    d.daysOverdue > 0 ? overdueChip(d.daysOverdue) : cardNotOverdue,
  ];
  return parts.join(', ');
}

const List<String> _monthShort = [
  'янв',
  'фев',
  'мар',
  'апр',
  'май',
  'июн',
  'июл',
  'авг',
  'сен',
  'окт',
  'ноя',
  'дек',
];

String monthShort(CalendarDate d) => _monthShort[d.month - 1];

// Лист «Сортировка и фильтры».
const String sheetSortTitle = 'Сортировка';
const String sheetShowTitle = 'Показать';
const String sheetHideSmall = 'Не показывать долги до 1 000 ₽';
const String sheetHideAdvances = 'Не показывать авансы поставщикам';
const String sheetDone = 'Готово';

String sortLabel(DebtSort s) => switch (s) {
  DebtSort.amount => 'По сумме',
  DebtSort.age => 'По возрасту счёта',
  DebtSort.name => 'По имени',
};

String filterLabel(DebtFilter f) => switch (f) {
  DebtFilter.all => 'Все',
  DebtFilter.overdue => 'Просроченные',
  DebtFilter.over30 => 'Старше 30 дней',
  DebtFilter.large => 'Крупные, от 100 тыс. ₽',
};
