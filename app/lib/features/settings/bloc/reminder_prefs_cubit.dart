import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/reminder_prefs.dart';

/// Личные настройки напоминаний о сроках (ключ — `deadlineKey`). Состояние — только срок с личным выбором («включено» с числом дней или
/// «выключено»); остальные сроки идут «как в настройках». Пишется на устройство при каждой смене.
class ReminderPrefsCubit extends Cubit<Map<String, PersonalReminder>> {
  ReminderPrefsCubit(this._store) : super(const {});

  final ReminderPrefsStore _store;

  /// Читает сохранённое (при старте приложения).
  Future<void> load() async {
    final saved = await _store.read();
    if (!isClosed) emit(saved);
  }

  /// Личный выбор срока; `null` — вернуть «как в настройках».
  Future<void> set(String key, PersonalReminder? value) async {
    final next = {...state};
    if (value == null) {
      next.remove(key);
    } else {
      next[key] = value;
    }
    if (_same(next, state)) return;
    emit(next);
    await _store.write(next);
  }

  /// Убирает настройки сроков, которых больше нет в данных (дату срока поменяли или срок прошёл): «осиротевших» записей не остаётся.
  Future<void> prune(Set<String> existing) async {
    final next = {
      for (final e in state.entries)
        if (existing.contains(e.key)) e.key: e.value,
    };
    if (next.length == state.length) return;
    emit(next);
    await _store.write(next);
  }

  static bool _same(
    Map<String, PersonalReminder> a,
    Map<String, PersonalReminder> b,
  ) =>
      a.length == b.length &&
      a.entries.every((e) => b.containsKey(e.key) && b[e.key] == e.value);
}
