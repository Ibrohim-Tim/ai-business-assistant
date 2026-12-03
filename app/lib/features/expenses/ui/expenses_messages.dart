import '../../../core/format/money.dart';
import '../data/expenses_models.dart';

// Тексты экранов «Расходы». Числа, доли и фразы сравнения приходят готовыми с сервера; здесь только подписи и склейка.

const String expensesTitle = 'Расходы';
const String expensesMoreLabel = 'Расходы';
const String expensesBackLabel = 'Расходы';
const String expensesBackSemantics = 'Назад к расходам';
const String moreBackLabel = 'Ещё';
const String moreBackSemantics = 'Назад к разделу «Ещё»';
const String rangeGroupLabel = 'Период расходов';
const String noSpendingText = 'Расходов за период нет.';
const String noDataText =
    'Данных пока нет: синхронизация с учётом ещё не прошла.';
const String reviewAction = 'Проверить';
const String reviewTitle = 'Требует проверки';
const String reviewEmptyText = 'Платежей без категории нет.';
const String reviewIntro =
    'Платежи, которые не удалось отнести к статье расходов. Назначьте категорию, и суммы на экранах пересчитаются.';
const String assignAction = 'Назначить';
const String savingText = 'Сохраняю…';
const String assignSheetTitle = 'Выберите статью';
const String rememberLabel = 'Запомнить для этого поставщика';
const String assignFailedText = 'Не удалось сохранить. Повторите.';
const String noCategoriesText = 'У вас пока нет статей для выбора.';
const String loadMoreAction = 'Показать ещё';
const String uncategorizedName = 'Без категории';
const String suppliersEmpty = 'Платежей за период нет.';
const String truncatedNote = 'Показаны последние платежи.';

String otherLabel(int count) => 'Остальное ($count)';

String uncategorizedPlaque(int shareBps) =>
    '${formatPercentBps(shareBps)} расходов без категории';

String uncategorizedSpeech(int shareBps) =>
    '${formatPercentBps(shareBps)} расходов без категории. Нажмите, чтобы проверить';

/// Название статьи для показа: «Требует проверки» это платежи без категории.
String categoryDisplayName(ExpenseCategoryRow row) =>
    row.needsReview ? uncategorizedName : row.name;

String backSemanticsFor(String label) => 'Назад: $label';

/// Подпись изменения статьи к прошлому периоду словами (не только цветом и стрелкой).
String changeText(ExpenseCategoryRow row) => switch (row.direction) {
  ChangeDirection.up =>
    row.changeBps == null
        ? 'Выросли'
        : 'Выросли на ${formatPercentBps(row.changeBps!.abs())}',
  ChangeDirection.down =>
    row.changeBps == null
        ? 'Снизились'
        : 'Снизились на ${formatPercentBps(row.changeBps!.abs())}',
  ChangeDirection.fresh => 'Раньше не было',
  ChangeDirection.flat => 'Без изменений',
  ChangeDirection.none => '',
};

String paymentLine(PaymentRow p) => '${p.counterparty} · ${p.docKind}';

String reviewCountText(int count, int totalKopecks) =>
    '$count ${_plural(count, 'платёж', 'платежа', 'платежей')} на ${formatKopecks(totalKopecks)}';

String _plural(int n, String one, String few, String many) {
  final mod100 = n % 100;
  if (mod100 >= 11 && mod100 <= 14) return many;
  return switch (n % 10) {
    1 => one,
    2 || 3 || 4 => few,
    _ => many,
  };
}
