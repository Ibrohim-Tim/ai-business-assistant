import '../../../core/format/calendar_date.dart';
import '../data/control_models.dart';

// Тексты экранов «Контроль учёта». Заголовки, числа и вопросы находок приходят с сервера готовыми.

const String controlTitle = 'Контроль учёта';
const String controlMoreLabel = 'Контроль учёта';
const String controlBackLabel = 'Контроль учёта';
const String controlBackSemantics = 'Назад к контролю учёта';
const String allClearText = 'Всё в порядке: замечаний к учёту нет.';
const String noDataYetText =
    'Данных пока нет: синхронизация с учётом ещё не прошла.';
const String qualityRowLabel = 'Качество данных';
const String qualityTitle = 'Качество данных';
const String questionTitle = 'Вопрос бухгалтеру';
const String markCheckedAction = 'Отметить проверенным';
const String hideAction = 'Скрыть';
const String restoreAction = 'Вернуть в список';
const String statusFailedText = 'Не удалось сохранить. Повторите.';
const String factsTitle = 'Ключевые числа';
const String coverageTitle = 'Покрытие данных';
const String checksTitle = 'Проверки';
const String qualitySourceLabel = 'Источник';
const String qualityUpdatedLabel = 'Обновлено';
const String qualityPeriodLabel = 'Период данных';
const String noChecksText = 'Сверки с внешними данными пока не загружены.';

String importanceLabel(Importance i) => switch (i) {
  Importance.important => 'Важно',
  Importance.attention => 'Внимание',
  Importance.info => 'К сведению',
};

String resolvedToggle(int count, bool shown) =>
    '${shown ? 'Скрыть' : 'Показать'} скрытые и проверенные ($count)';

String statusLabel(FindingStatus s) => switch (s) {
  FindingStatus.checked => 'Проверено',
  FindingStatus.hidden => 'Скрыто',
  FindingStatus.open => '',
};

String manualProgress(int checked, int total) =>
    'Вручную проверено $checked из $total';

String dataPeriod(CalendarDate? from, CalendarDate? to) {
  if (from == null || to == null) return '';
  return '${formatLongDate(from)} — ${formatLongDate(to)}';
}

String summaryCardText(int important) {
  final mod100 = important % 100;
  final word = mod100 >= 11 && mod100 <= 14
      ? 'важных замечаний'
      : switch (important % 10) {
          1 => 'важное замечание',
          2 || 3 || 4 => 'важных замечания',
          _ => 'важных замечаний',
        };
  return '$important $word к учёту';
}
