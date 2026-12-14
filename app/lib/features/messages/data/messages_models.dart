import '../../../core/format/calendar_date.dart';
import '../../control/data/control_models.dart' show Importance;

/// Сообщение экрана из реестра сервера (docs/design/messages.md): текст готов, число и ставка подставлены сервером. Незнакомая важность
/// читается как «к сведению», незнакомая ссылка и лишние поля пропускаются.
class ScreenMessage {
  const ScreenMessage({
    required this.id,
    required this.key,
    required this.importance,
    required this.text,
    this.amountKopecks,
    this.linkScreen,
    this.title,
    this.dueDate,
  });

  factory ScreenMessage.fromJson(Map<String, dynamic> json) => ScreenMessage(
    id: json['id'] as String,
    key: json['key'] as String,
    importance: Importance.parse(json['importance']),
    text: json['text'] as String,
    amountKopecks: json['amount_kopecks'] as int?,
    linkScreen: (json['link'] is Map<String, dynamic>)
        ? (json['link'] as Map<String, dynamic>)['screen'] as String?
        : null,
    title: json['title'] as String?,
    dueDate: switch (json['due_date']) {
      final String s => CalendarDate.tryParse(s),
      _ => null,
    },
  );

  final String id, key, text;
  final Importance importance;
  final int? amountKopecks;

  /// Главный экран проблемы, если сообщение показано на другом экране (ссылка вместо полного текста).
  final String? linkScreen;

  /// У сообщения-срока: название срока и день; из них ставится напоминание (S4). Остальные сообщения даты не имеют.
  final String? title;
  final CalendarDate? dueDate;
}

/// Ответ `GET /v1/messages`: показанные сообщения и сколько скрыто за «Ещё N».
class ScreenMessages {
  const ScreenMessages({required this.items, required this.more});

  factory ScreenMessages.fromJson(Map<String, dynamic> json) => ScreenMessages(
    items: [
      for (final raw in (json['items'] as List<dynamic>? ?? const []))
        ScreenMessage.fromJson(raw as Map<String, dynamic>),
    ],
    more: json['more'] as int? ?? 0,
  );

  final List<ScreenMessage> items;
  final int more;
}
