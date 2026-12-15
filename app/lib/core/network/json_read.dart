import '../format/calendar_date.dart';
import 'api_error.dart';

// Общие помощники разбора JSON ответов. Три семейства, и они различаются намеренно (каждая модель берёт то, на что опираются её
// тесты и контракт):
//  - строгие: плохое значение даёт [ApiBadResponse] (ошибка секции «ответ повреждён»);
//  - мягкие: плохое значение даёт `null` (необязательное поле, неразобранное не ломает ответ);
//  - «по приведению» (`cast*`): ошибка приведения типа или [FormatException], которые cubit с таким разбором тоже читает как
//    «ответ повреждён» (`MoneyCubit`).
// Менять семейство у существующего поля нельзя без решения: это меняет, какой ответ считается повреждённым.

/// Объект JSON, иначе [ApiBadResponse].
Map<String, dynamic> asMap(Object? v) {
  if (v is Map<String, dynamic>) return v;
  throw const ApiBadResponse();
}

/// Список JSON, иначе [ApiBadResponse].
List<Object?> asList(Object? v) {
  if (v is List) return v;
  throw const ApiBadResponse();
}

/// Список объектов по ключу [key]; не список или не объект в списке — [ApiBadResponse].
List<Map<String, dynamic>> mapList(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is! List) throw const ApiBadResponse();
  return [for (final e in v) asMap(e)];
}

/// Целое по ключу; нет ключа, `null` или другой тип — [ApiBadResponse].
int readInt(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is int) return v;
  throw const ApiBadResponse();
}

/// Целое или `null`. [keyRequired]: отсутствие ключа тоже нарушение контракта (`null` в ответе означает «неизвестно», а нет ключа —
/// повреждённый ответ); без него отсутствующий ключ читается как `null`.
int? readIntOrNull(
  Map<String, dynamic> json,
  String key, {
  bool keyRequired = false,
}) {
  if (keyRequired && !json.containsKey(key)) throw const ApiBadResponse();
  final v = json[key];
  if (v == null) return null;
  if (v is int) return v;
  throw const ApiBadResponse();
}

/// Булево по ключу; иначе [ApiBadResponse].
bool readBool(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is bool) return v;
  throw const ApiBadResponse();
}

/// Строка по ключу (пустая допустима); иначе [ApiBadResponse].
String readString(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is String) return v;
  throw const ApiBadResponse();
}

/// Непустая строка: пробельная и пустая тоже [ApiBadResponse]; значение возвращается как пришло, без обрезки.
String readText(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is! String || v.trim().isEmpty) throw const ApiBadResponse();
  return v;
}

/// Дата `ГГГГ-ММ-ДД` из значения; `null`, не строка и неразбираемая дата — [ApiBadResponse].
CalendarDate dateOf(Object? v) {
  if (v is! String) throw const ApiBadResponse();
  return CalendarDate.tryParse(v) ?? (throw const ApiBadResponse());
}

/// Дата или `null`; присутствующее, но плохое значение — [ApiBadResponse].
CalendarDate? dateOrNullOf(Object? v) => v == null ? null : dateOf(v);

/// Дата по ключу, обязательная.
CalendarDate readDate(Map<String, dynamic> json, String key) =>
    dateOf(json[key]);

/// Дата по ключу или `null`; плохое значение — [ApiBadResponse]. [keyRequired] как у [readIntOrNull].
CalendarDate? readDateOrNull(
  Map<String, dynamic> json,
  String key, {
  bool keyRequired = false,
}) {
  if (keyRequired && !json.containsKey(key)) throw const ApiBadResponse();
  return dateOrNullOf(json[key]);
}

/// Мягкая дата: нет ключа, не строка или неразбираемая дата дают `null`, ошибки нет.
CalendarDate? softDate(Map<String, dynamic> json, String key) {
  final v = json[key];
  return v is String ? CalendarDate.tryParse(v) : null;
}

/// Дата по приведению: `null` остаётся `null`, не строка — ошибка приведения типа, неразбираемая — [FormatException].
CalendarDate? castDate(Object? value) => value == null
    ? null
    : CalendarDate.tryParse(value as String) ??
          (throw const FormatException('Некорректная дата'));

/// Список объектов по приведению: `null` — пустой список, не список или не объект — ошибка приведения типа.
List<T> castList<T>(Object? value, T Function(Map<String, dynamic>) parse) =>
    (value as List<dynamic>? ?? const [])
        .map((row) => parse(row as Map<String, dynamic>))
        .toList();

/// Список объектов по ключу, строгий и неизменяемый (`null`, не список или не объект в списке — [ApiBadResponse]).
List<T> readList<T>(
  Map<String, dynamic> json,
  String key,
  T Function(Map<String, dynamic>) parse,
) {
  final raw = json[key];
  if (raw is! List) throw const ApiBadResponse();
  final out = <T>[];
  for (final item in raw) {
    if (item is! Map<String, dynamic>) throw const ApiBadResponse();
    out.add(parse(item));
  }
  return List.unmodifiable(out);
}
