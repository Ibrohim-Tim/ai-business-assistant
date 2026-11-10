export '../../../core/state/failure_texts.dart';

/// Заголовок экрана и подпись вкладки.
const String overviewTitle = 'Обзор';
const String insightTitle = 'Главное сегодня';
const String balanceTitle = 'Остаток денег';

/// Пустое состояние обеих секций: сервер данных ещё не получил. Здесь никогда не показывается «0 ₽».
const String noDataText = 'Данных ещё нет, синхронизация не прошла';

/// Подпись свежести: дата данных, а не время обновления.
String freshnessText(String date) => 'Данные на $date';
