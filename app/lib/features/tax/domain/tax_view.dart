/// Тексты экранов «Налоги»: чистые функции без виджетов. Числа, даты и состав расходов приходят с сервера; здесь только запись словами.
library;

import '../data/tax_models.dart';

/// Ставка в базисных пунктах: 500 → «5%», 650 → «6,5%».
String formatRate(int bps) {
  final whole = bps ~/ 100;
  final rest = bps % 100;
  if (rest == 0) return '$whole%';
  final digits = rest
      .toString()
      .padLeft(2, '0')
      .replaceFirst(RegExp(r'0$'), '');
  return '$whole,$digits%';
}

String tagLabel(TaxAmountTag tag) => switch (tag) {
  TaxAmountTag.known => 'сумма известна',
  TaxAmountTag.estimate => 'оценка',
  TaxAmountTag.unknown => 'сумма неизвестна',
};

/// Подпись периода года под строкой таблицы.
String periodStatusNote(TaxQuarter q) => switch (q.status) {
  TaxPeriodStatus.closed => 'Период закрыт, расчёт по данным учёта',
  TaxPeriodStatus.partial => 'Период идёт: расчёт по данным на последнюю дату',
  TaxPeriodStatus.future => 'Период ещё не начался',
};

/// «Сегодня», «завтра», «через 11 дн.», «просрочено на 3 дн.».
String dueNote(int days) {
  if (days == 0) return 'сегодня';
  if (days == 1) return 'завтра';
  if (days < 0) return 'просрочено на ${-days} дн.';
  return 'через $days дн.';
}

/// Подпись периода в расчёте: «Полугодие 2026».
String usnTitle(TaxUsn u) => '${u.label} ${u.year}';

const List<(String, String)> taxPeriodOptions = [
  ('q1', '1 кв.'),
  ('h1', 'Полугодие'),
  ('m9', '9 мес.'),
  ('year', 'Год'),
];

const List<(String, String)> taxCalendarFilters = [
  ('all', 'Все'),
  ('payments', 'Платежи'),
  ('reports', 'Отчёты'),
];
