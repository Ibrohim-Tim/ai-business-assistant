import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/format/calendar_date.dart';

/// Личная настройка напоминания об одном сроке. Нет записи — «как в настройках» (следует общему переключателю). [on] — напоминать за
/// [days] дней (0 — в день срока), иначе выключено.
class PersonalReminder extends Equatable {
  const PersonalReminder.on(this.days) : on = true;
  const PersonalReminder.off() : on = false, days = 0;

  final bool on;
  final int days;

  /// Допустимые варианты: за 1 день, за 3 дня, в день срока.
  static const List<int> choices = [1, 3, 0];

  static String encode(PersonalReminder r) => r.on ? 'on:${r.days}' : 'off';

  /// Нечитаемое значение даёт `null` (запись пропускается, срок идёт «как в настройках»).
  static PersonalReminder? decode(Object? raw) {
    if (raw == 'off') return const PersonalReminder.off();
    if (raw is String && raw.startsWith('on:')) {
      final days = int.tryParse(raw.substring(3));
      if (days != null && choices.contains(days)) {
        return PersonalReminder.on(days);
      }
    }
    return null;
  }

  @override
  List<Object?> get props => [on, days];
}

/// Стабильный идентификатор срока: ключ сообщения реестра (`deadline.due|название|2026-12-28`): название и день. Другая дата срока даёт
/// другой ключ, поэтому личная настройка прежнего срока на новый не переходит.
String deadlineKey(String title, CalendarDate due) {
  String two(int v) => v.toString().padLeft(2, '0');
  return 'deadline.due|$title|${due.year.toString().padLeft(4, '0')}-${two(due.month)}-${two(due.day)}';
}

/// Где личные настройки напоминаний лежат на устройстве (`shared_preferences`, ключ [reminderPrefsKey]; сервер о них не знает).
abstract class ReminderPrefsStore {
  Future<Map<String, PersonalReminder>> read();
  Future<void> write(Map<String, PersonalReminder> prefs);
}

const String reminderPrefsKey = 'settings_reminder_prefs_v1';

class SharedPrefsReminderPrefsStore implements ReminderPrefsStore {
  @override
  Future<Map<String, PersonalReminder>> read() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(
        reminderPrefsKey,
      );
      if (raw == null) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries)
          if (e.key is String && PersonalReminder.decode(e.value) != null)
            e.key as String: PersonalReminder.decode(e.value)!,
      };
    } on Object {
      return {};
    }
  }

  @override
  Future<void> write(Map<String, PersonalReminder> prefs) async {
    try {
      final p = await SharedPreferences.getInstance();
      if (prefs.isEmpty) {
        await p.remove(reminderPrefsKey);
      } else {
        await p.setString(
          reminderPrefsKey,
          jsonEncode({
            for (final e in prefs.entries)
              e.key: PersonalReminder.encode(e.value),
          }),
        );
      }
    } on Object {
      // выбор действует до закрытия приложения
    }
  }
}

class MemoryReminderPrefsStore implements ReminderPrefsStore {
  MemoryReminderPrefsStore([Map<String, PersonalReminder>? initial])
    : value = {...?initial};

  Map<String, PersonalReminder> value;
  int writes = 0;

  @override
  Future<Map<String, PersonalReminder>> read() async => {...value};

  @override
  Future<void> write(Map<String, PersonalReminder> prefs) async {
    writes++;
    value = {...prefs};
  }
}
