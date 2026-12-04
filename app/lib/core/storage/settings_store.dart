import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

/// Тема приложения: как в системе, светлая или тёмная.
enum ThemeChoice {
  system('system', ThemeMode.system),
  light('light', ThemeMode.light),
  dark('dark', ThemeMode.dark);

  const ThemeChoice(this.code, this.mode);

  /// Значение в хранилище (закрытый список, не меняется между версиями).
  final String code;
  final ThemeMode mode;

  static ThemeChoice fromCode(Object? code) => values.firstWhere(
    (v) => v.code == code,
    orElse: () => ThemeChoice.system,
  );
}

/// Размер текста: как в системе, крупнее, максимальный (множитель к системному масштабу, см. `composeTextScaler`).
enum TextSizeChoice {
  system('system', 1.0),
  larger('larger', 1.15),
  largest('largest', 1.3);

  const TextSizeChoice(this.code, this.factor);

  final String code;
  final double factor;

  static TextSizeChoice fromCode(Object? code) => values.firstWhere(
    (v) => v.code == code,
    orElse: () => TextSizeChoice.system,
  );
}

/// Сортировка списков по умолчанию («Долги»): по сумме, по дате (возрасту счёта) или по имени.
enum ListSortChoice {
  amount('amount'),
  date('date'),
  name('name');

  const ListSortChoice(this.code);

  final String code;

  static ListSortChoice fromCode(Object? code) => values.firstWhere(
    (v) => v.code == code,
    orElse: () => ListSortChoice.amount,
  );
}

/// Какие долги показывать на экране «Долги»: все, просроченные, старше 30 дней, крупные (от 100 тыс. ₽). Выбор запоминается.
enum DebtsFilterChoice {
  all('all'),
  overdue('overdue'),
  over30('over30'),
  large('large');

  const DebtsFilterChoice(this.code);

  final String code;

  static DebtsFilterChoice fromCode(Object? code) => values.firstWhere(
    (v) => v.code == code,
    orElse: () => DebtsFilterChoice.all,
  );
}

/// Напоминания о сроках: выключены или за 1, 3, 7 дней. Локальные уведомления телефона, сервер о них не знает.
enum ReminderChoice {
  off('off', 0),
  oneDay('1', 1),
  threeDays('3', 3),
  sevenDays('7', 7);

  const ReminderChoice(this.code, this.days);

  final String code;

  /// За сколько дней напоминать; 0 — не напоминать.
  final int days;

  bool get enabled => days > 0;

  static ReminderChoice fromCode(Object? code) => values.firstWhere(
    (v) => v.code == code,
    orElse: () => ReminderChoice.off,
  );
}

/// Настройки устройства (несекретные): значения по умолчанию действуют на первом запуске и при любом нечитаемом значении.
class AppSettings extends Equatable {
  const AppSettings({
    this.theme = ThemeChoice.system,
    this.textSize = TextSizeChoice.system,
    this.hideAmounts = false,
    this.reminders = ReminderChoice.off,
    this.listSort = ListSortChoice.amount,
    this.debtsFilter = DebtsFilterChoice.all,
    this.debtsHideSmall = false,
    this.debtsHideAdvances = false,
  });

  static const AppSettings defaults = AppSettings();

  final ThemeChoice theme;
  final TextSizeChoice textSize;

  /// «Скрывать суммы»: денежные значения на экранах, в подписях для диктора и в напоминаниях заменяются на «•••».
  final bool hideAmounts;

  /// «Напоминания о сроках»; по умолчанию выключены (включение просит разрешение системы).
  final ReminderChoice reminders;

  /// Сортировка списков по умолчанию; экран «Долги» берёт её и меняет в листе «Сортировка и фильтры».
  final ListSortChoice listSort;

  /// «Долги»: запомненные фильтр и два переключателя («не показывать до 1 000 ₽», «не показывать авансы поставщикам»).
  final DebtsFilterChoice debtsFilter;
  final bool debtsHideSmall;
  final bool debtsHideAdvances;

  AppSettings copyWith({
    ThemeChoice? theme,
    TextSizeChoice? textSize,
    bool? hideAmounts,
    ReminderChoice? reminders,
    ListSortChoice? listSort,
    DebtsFilterChoice? debtsFilter,
    bool? debtsHideSmall,
    bool? debtsHideAdvances,
  }) => AppSettings(
    theme: theme ?? this.theme,
    textSize: textSize ?? this.textSize,
    hideAmounts: hideAmounts ?? this.hideAmounts,
    reminders: reminders ?? this.reminders,
    listSort: listSort ?? this.listSort,
    debtsFilter: debtsFilter ?? this.debtsFilter,
    debtsHideSmall: debtsHideSmall ?? this.debtsHideSmall,
    debtsHideAdvances: debtsHideAdvances ?? this.debtsHideAdvances,
  );

  @override
  List<Object?> get props => [
    theme,
    textSize,
    hideAmounts,
    reminders,
    listSort,
    debtsFilter,
    debtsHideSmall,
    debtsHideAdvances,
  ];
}

/// Хранилище настроек устройства. Секретов в нём нет (настройки защиты живут в Keychain рядом с кодом, этап S2).
abstract interface class SettingsStore {
  /// Читает все настройки; нечитаемое или неизвестное значение даёт значение по умолчанию, сбой чтения не бросается.
  Future<AppSettings> read();
  Future<void> writeTheme(ThemeChoice value);
  Future<void> writeTextSize(TextSizeChoice value);
  Future<void> writeHideAmounts(bool value);
  Future<void> writeReminders(ReminderChoice value);
  Future<void> writeListSort(ListSortChoice value);
  Future<void> writeDebtsFilter(DebtsFilterChoice value);
  Future<void> writeDebtsHideSmall(bool value);
  Future<void> writeDebtsHideAdvances(bool value);
}

/// `shared_preferences` (UserDefaults на iOS). Ключи с версией: переименование ключа это миграция (читается старый, пишется новый).
class PreferencesSettingsStore implements SettingsStore {
  static const String themeKey = 'settings_theme_v1';
  static const String textSizeKey = 'settings_text_size_v1';
  static const String hideAmountsKey = 'settings_hide_amounts_v1';
  static const String remindersKey = 'settings_reminders_v1';
  static const String listSortKey = 'settings_list_sort_v1';
  static const String debtsFilterKey = 'settings_debts_filter_v1';
  static const String debtsHideSmallKey = 'settings_debts_hide_small_v1';
  static const String debtsHideAdvancesKey = 'settings_debts_hide_advances_v1';

  @override
  Future<AppSettings> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return AppSettings(
        theme: ThemeChoice.fromCode(_string(prefs, themeKey)),
        textSize: TextSizeChoice.fromCode(_string(prefs, textSizeKey)),
        // только «on» включает скрытие: нечитаемое значение даёт умолчание (суммы показаны)
        hideAmounts: _string(prefs, hideAmountsKey) == 'on',
        reminders: ReminderChoice.fromCode(_string(prefs, remindersKey)),
        listSort: ListSortChoice.fromCode(_string(prefs, listSortKey)),
        debtsFilter: DebtsFilterChoice.fromCode(_string(prefs, debtsFilterKey)),
        debtsHideSmall: _string(prefs, debtsHideSmallKey) == 'on',
        debtsHideAdvances: _string(prefs, debtsHideAdvancesKey) == 'on',
      );
    } on Object {
      return AppSettings.defaults;
    }
  }

  /// Значение не строка (повреждено или записано другой версией) читается как «нет значения».
  static String? _string(SharedPreferences prefs, String key) {
    final v = prefs.get(key);
    return v is String ? v : null;
  }

  @override
  Future<void> writeTheme(ThemeChoice value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(themeKey, value.code);
  }

  @override
  Future<void> writeTextSize(TextSizeChoice value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(textSizeKey, value.code);
  }

  @override
  Future<void> writeHideAmounts(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(hideAmountsKey, value ? 'on' : 'off');
  }

  @override
  Future<void> writeReminders(ReminderChoice value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(remindersKey, value.code);
  }

  @override
  Future<void> writeListSort(ListSortChoice value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(listSortKey, value.code);
  }

  @override
  Future<void> writeDebtsFilter(DebtsFilterChoice value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(debtsFilterKey, value.code);
  }

  @override
  Future<void> writeDebtsHideSmall(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(debtsHideSmallKey, value ? 'on' : 'off');
  }

  @override
  Future<void> writeDebtsHideAdvances(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(debtsHideAdvancesKey, value ? 'on' : 'off');
  }
}

/// Хранилище в памяти: значение по умолчанию у приложения без настоящего хранилища (тесты других экранов) и подставка в тестах.
class MemorySettingsStore implements SettingsStore {
  MemorySettingsStore([AppSettings initial = AppSettings.defaults])
    : _value = initial;

  AppSettings _value;

  /// Сколько записей выполнено (для проверок «записано один раз»).
  int writes = 0;

  @override
  Future<AppSettings> read() async => _value;

  @override
  Future<void> writeTheme(ThemeChoice value) async {
    writes++;
    _value = _value.copyWith(theme: value);
  }

  @override
  Future<void> writeTextSize(TextSizeChoice value) async {
    writes++;
    _value = _value.copyWith(textSize: value);
  }

  @override
  Future<void> writeHideAmounts(bool value) async {
    writes++;
    _value = _value.copyWith(hideAmounts: value);
  }

  @override
  Future<void> writeReminders(ReminderChoice value) async {
    writes++;
    _value = _value.copyWith(reminders: value);
  }

  @override
  Future<void> writeListSort(ListSortChoice value) async {
    writes++;
    _value = _value.copyWith(listSort: value);
  }

  @override
  Future<void> writeDebtsFilter(DebtsFilterChoice value) async {
    writes++;
    _value = _value.copyWith(debtsFilter: value);
  }

  @override
  Future<void> writeDebtsHideSmall(bool value) async {
    writes++;
    _value = _value.copyWith(debtsHideSmall: value);
  }

  @override
  Future<void> writeDebtsHideAdvances(bool value) async {
    writes++;
    _value = _value.copyWith(debtsHideAdvances: value);
  }
}
