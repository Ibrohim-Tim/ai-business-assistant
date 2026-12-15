/// Форма слова по числу (русский язык): 1, 21, 101 — [one]; 2–4, 22–24 — [few]; 0, 5–20, 25–30, 11–14 — [many]. Знак числа не влияет.
String pluralRu(int n, String one, String few, String many) {
  final v = n.abs();
  final last2 = v % 100;
  final last = v % 10;
  if (last2 >= 11 && last2 <= 14) return many;
  if (last == 1) return one;
  if (last >= 2 && last <= 4) return few;
  return many;
}

/// «Ещё 24 платежа»: число и слово по смыслу в нужной форме (строка «Ещё N …» вместо кнопки «Показать ещё»).
String moreLabel(int n, String one, String few, String many) =>
    'Ещё $n ${pluralRu(n, one, few, many)}';

/// Слова строки «Ещё N …» для списков приложения.
String morePayments(int n) => moreLabel(n, 'платёж', 'платежа', 'платежей');
String moreDeadlines(int n) => moreLabel(n, 'срок', 'срока', 'сроков');
String moreMessages(int n) =>
    moreLabel(n, 'сообщение', 'сообщения', 'сообщений');
String moreCounterparties(int n) =>
    moreLabel(n, 'контрагент', 'контрагента', 'контрагентов');
