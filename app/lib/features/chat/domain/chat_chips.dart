import '../data/chat_models.dart';

/// Безопасный текст вместо ответа, статус которого приложение не поняло (`status` новее приложения).
const String chatUnavailableText =
    'Не получилось показать ответ. Выберите вопрос из списка.';

/// Приветствие пустого чата (утверждено владельцем 2026-11-29).
const String chatGreeting =
    'Спросите про деньги, долги или сроки. Отвечаю по вашим данным.';

/// Раздел стартовых чипов экрана.
class ChatChipGroup {
  const ChatChipGroup({required this.title, required this.chips});

  final String title;
  final List<ChatChip> chips;
}

/// Стартовые чипы по разделам: десять вопросов владельца (все считаются из существующих отчётов) и «Расходы за прошлый месяц».
/// Подписи и ключи совпадают с чипами сервера (`backend/internal/chat`), период у расходов и прибыли — `this_month`.
const List<ChatChipGroup> chatChipGroups = [
  ChatChipGroup(
    title: 'Деньги',
    chips: [
      ChatChip(label: 'Сколько на счетах?', intent: 'balance_now'),
      ChatChip(label: 'На сколько хватит денег?', intent: 'balance_runway'),
    ],
  ),
  ChatChipGroup(
    title: 'Долги',
    chips: [
      ChatChip(label: 'Кто мне должен?', intent: 'receivables_total'),
      ChatChip(label: 'Кто просрочил платёж?', intent: 'receivables_overdue'),
      ChatChip(label: 'Что я должен?', intent: 'payables_total'),
    ],
  ),
  ChatChipGroup(
    title: 'Расходы и прибыль',
    chips: [
      ChatChip(
        label: 'Расходы за месяц',
        intent: 'expenses_total',
        period: 'this_month',
      ),
      ChatChip(
        label: 'Расходы за прошлый месяц',
        intent: 'expenses_total',
        period: 'last_month',
      ),
      ChatChip(
        label: 'Куда уходят деньги?',
        intent: 'expenses_top',
        period: 'this_month',
      ),
      ChatChip(
        label: 'Прибыль за месяц',
        intent: 'profit_total',
        period: 'this_month',
      ),
    ],
  ),
  ChatChipGroup(
    title: 'Сроки',
    chips: [
      ChatChip(label: 'Ближайшие сроки', intent: 'deadlines_next'),
      ChatChip(
        label: 'Какие платежи на этой неделе?',
        intent: 'payables_due_week',
      ),
    ],
  ),
];

/// Все стартовые чипы подряд (варианты безопасного ответа).
final List<ChatChip> chatStarterChips = [
  for (final g in chatChipGroups) ...g.chips,
];
