import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/storage/settings_store.dart';

/// Настройки устройства в памяти приложения. Новое значение применяется сразу (состояние меняется до записи), запись идёт следом;
/// сбой записи значение не откатывает: оно действует до закрытия приложения.
class SettingsCubit extends Cubit<AppSettings> {
  SettingsCubit(this._store, [super.initial = AppSettings.defaults]);

  final SettingsStore _store;

  /// Читает настройки из хранилища до первого кадра, чтобы тёмная тема не вспыхивала светлой на холодном старте.
  static Future<SettingsCubit> restore(SettingsStore store) async =>
      SettingsCubit(store, await store.read());

  Future<void> setTheme(ThemeChoice value) async {
    if (state.theme == value) return;
    emit(state.copyWith(theme: value));
    try {
      await _store.writeTheme(value);
    } on Object {
      // значение действует до закрытия приложения
    }
  }

  Future<void> setHideAmounts(bool value) async {
    if (state.hideAmounts == value) return;
    emit(state.copyWith(hideAmounts: value));
    try {
      await _store.writeHideAmounts(value);
    } on Object {
      // значение действует до закрытия приложения
    }
  }

  Future<void> setReminders(ReminderChoice value) async {
    if (state.reminders == value) return;
    emit(state.copyWith(reminders: value));
    try {
      await _store.writeReminders(value);
    } on Object {
      // значение действует до закрытия приложения
    }
  }

  Future<void> setListSort(ListSortChoice value) async {
    if (state.listSort == value) return;
    emit(state.copyWith(listSort: value));
    try {
      await _store.writeListSort(value);
    } on Object {
      // значение действует до закрытия приложения
    }
  }

  /// Фильтр и два переключателя экрана «Долги» одним действием (лист «Сортировка и фильтры»): одно применение, до трёх записей.
  Future<void> setDebtsView({
    DebtsFilterChoice? filter,
    bool? hideSmall,
    bool? hideAdvances,
  }) async {
    final next = state.copyWith(
      debtsFilter: filter,
      debtsHideSmall: hideSmall,
      debtsHideAdvances: hideAdvances,
    );
    if (next == state) return;
    final old = state;
    emit(next);
    try {
      if (next.debtsFilter != old.debtsFilter) {
        await _store.writeDebtsFilter(next.debtsFilter);
      }
      if (next.debtsHideSmall != old.debtsHideSmall) {
        await _store.writeDebtsHideSmall(next.debtsHideSmall);
      }
      if (next.debtsHideAdvances != old.debtsHideAdvances) {
        await _store.writeDebtsHideAdvances(next.debtsHideAdvances);
      }
    } on Object {
      // значения действуют до закрытия приложения
    }
  }

  Future<void> setTextSize(TextSizeChoice value) async {
    if (state.textSize == value) return;
    emit(state.copyWith(textSize: value));
    try {
      await _store.writeTextSize(value);
    } on Object {
      // значение действует до закрытия приложения
    }
  }
}
