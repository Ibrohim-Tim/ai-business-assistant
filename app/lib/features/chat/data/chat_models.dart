import 'package:equatable/equatable.dart';

import '../domain/chat_chips.dart';

/// Исход ответа сервера. Незнакомый `status` приложение не показывает как есть: это [failed] с безопасным текстом
/// ([ChatAnswer.unavailable]).
enum ChatStatus {
  /// Ответ собран по данным клиента.
  ok,

  /// Данных пока нет (или за период их нет): текст в [ChatAnswer.message], цифр нет.
  noData,

  /// Отказ по принципу (совет, кредиты, «что если», прогноз): фиксированный текст сервера и варианты.
  refusal,

  /// «Не понял вопрос»: фиксированный текст и варианты.
  unclear,

  /// Ответ не прошёл проверку чисел на сервере, или приложение не поняло статус: безопасный текст без цифр.
  failed,
}

/// Главная цифра: подпись без двоеточия («Остаток на счетах») и значение («412 300 ₽»); клиент показывает их раздельно.
class ChatHeadline extends Equatable {
  const ChatHeadline({required this.label, required this.value});

  final String label;
  final String value;

  @override
  bool? get stringify => false; // в toString ни вопросов, ни ответов

  @override
  List<Object?> get props => [label, value];
}

/// Строка списка: контрагент, срок, статья расходов. Все три поля уже готовые тексты.
class ChatItem extends Equatable {
  const ChatItem({
    required this.name,
    required this.detail,
    required this.amount,
  });

  final String name;
  final String detail;
  final String amount;

  @override
  bool? get stringify => false; // в toString ни вопросов, ни ответов

  @override
  List<Object?> get props => [name, detail, amount];
}

/// Вопрос-чип: подпись для экрана и пара «интент, период», которую сервер принимает как `chip`. [period] есть только у интентов с
/// периодом (`this_month`, `last_month`, `YYYY-MM`).
class ChatChip extends Equatable {
  const ChatChip({required this.label, required this.intent, this.period});

  final String label;
  final String intent;
  final String? period;

  /// Тело поля `chip` запроса.
  Map<String, Object?> toJson() => {
    'intent': intent,
    if (period != null) 'period': period,
  };

  @override
  bool? get stringify => false; // в toString ни вопросов, ни ответов

  @override
  List<Object?> get props => [label, intent, period];
}

/// Ответ чата. Разбор терпим: незнакомые поля игнорируются, отсутствующие и неверного типа получают пустые значения, строки
/// списков неверной формы пропускаются; незнакомый или отсутствующий `status` даёт [ChatAnswer.unavailable].
class ChatAnswer extends Equatable {
  const ChatAnswer({
    required this.status,
    this.intent = '',
    this.period,
    this.title = '',
    this.disclaimer = '',
    this.headline,
    this.notes = const [],
    this.items = const [],
    this.message = '',
    this.asOf,
    this.dataLine = '',
    this.stale = false,
    this.suggestions = const [],
  });

  /// Безопасный ответ вместо непонятного: без цифр, с вариантами вопросов.
  factory ChatAnswer.unavailable() => ChatAnswer(
    status: ChatStatus.failed,
    message: chatUnavailableText,
    suggestions: chatStarterChips,
  );

  factory ChatAnswer.fromJson(Map<String, dynamic> json) {
    final status = switch (json['status']) {
      'ok' => ChatStatus.ok,
      'no_data' => ChatStatus.noData,
      'refusal' => ChatStatus.refusal,
      'unclear' => ChatStatus.unclear,
      'failed' => ChatStatus.failed,
      _ => null,
    };
    if (status == null) return ChatAnswer.unavailable();
    return ChatAnswer(
      status: status,
      intent: _string(json['intent']),
      period: _stringOrNull(json['period']),
      title: _string(json['title']),
      disclaimer: _string(json['disclaimer']),
      headline: _headline(json['headline']),
      notes: _strings(json['notes']),
      items: _items(json['items']),
      message: _string(json['message']),
      asOf: _stringOrNull(json['as_of']),
      dataLine: _string(json['data_line']),
      stale: json['stale'] == true,
      suggestions: _chips(json['suggestions']),
    );
  }

  final ChatStatus status;
  final String intent;

  /// Период ответа у интентов с периодом.
  final String? period;

  /// «Показываю: расходы за этот месяц»; у отказа и «не понял» пустой.
  final String title;
  final String disclaimer;
  final ChatHeadline? headline;
  final List<String> notes;
  final List<ChatItem> items;

  /// Текст целиком, когда главной цифры нет: «данных пока нет», пустой список, отказ, «не понял».
  final String message;

  /// Дата данных `YYYY-MM-DD` или `null`, пока данных нет.
  final String? asOf;

  /// «Данные на 29 сентября 2026 года»; пусто, пока данных нет.
  final String dataLine;

  /// Данные старше трёх суток.
  final bool stale;

  /// Чипы-продолжения или варианты после отказа: берутся только из ответа сервера.
  final List<ChatChip> suggestions;

  @override
  bool? get stringify => false; // в toString ни вопросов, ни ответов

  @override
  List<Object?> get props => [
    status,
    intent,
    period,
    title,
    disclaimer,
    headline,
    notes,
    items,
    message,
    asOf,
    dataLine,
    stale,
    suggestions,
  ];
}

String _string(Object? v) => v is String ? v : '';

String? _stringOrNull(Object? v) => v is String && v.isNotEmpty ? v : null;

List<String> _strings(Object? v) => v is List
    ? [
        for (final e in v)
          if (e is String && e.isNotEmpty) e,
      ]
    : const [];

ChatHeadline? _headline(Object? v) {
  if (v is! Map) return null;
  final label = v['label'];
  final value = v['value'];
  if (label is! String || value is! String || value.isEmpty) return null;
  return ChatHeadline(label: label, value: value);
}

List<ChatItem> _items(Object? v) => v is List
    ? [
        for (final e in v)
          if (e is Map)
            ChatItem(
              name: _string(e['name']),
              detail: _string(e['detail']),
              amount: _string(e['amount']),
            ),
      ]
    : const [];

List<ChatChip> _chips(Object? v) => v is List
    ? [
        for (final e in v)
          if (e is Map &&
              e['label'] is String &&
              (e['label'] as String).isNotEmpty &&
              e['intent'] is String &&
              (e['intent'] as String).isNotEmpty)
            ChatChip(
              label: e['label'] as String,
              intent: e['intent'] as String,
              period: _stringOrNull(e['period']),
            ),
      ]
    : const [];
