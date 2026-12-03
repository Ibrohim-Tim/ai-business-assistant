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

/// Настройки устройства (несекретные): значения по умолчанию действуют на первом запуске и при любом нечитаемом значении.
class AppSettings extends Equatable {
  const AppSettings({
    this.theme = ThemeChoice.system,
    this.textSize = TextSizeChoice.system,
    this.hideAmounts = false,
  });

  static const AppSettings defaults = AppSettings();

  final ThemeChoice theme;
  final TextSizeChoice textSize;

  /// «Скрывать суммы»: денежные значения на экранах, в подписях для диктора и в напоминаниях заменяются на «•••».
  final bool hideAmounts;

  AppSettings copyWith({
    ThemeChoice? theme,
    TextSizeChoice? textSize,
    bool? hideAmounts,
  }) => AppSettings(
    theme: theme ?? this.theme,
    textSize: textSize ?? this.textSize,
    hideAmounts: hideAmounts ?? this.hideAmounts,
  );

  @override
  List<Object?> get props => [theme, textSize, hideAmounts];
}

/// Хранилище настроек устройства. Секретов в нём нет (настройки защиты живут в Keychain рядом с кодом, этап S2).
abstract interface class SettingsStore {
  /// Читает все настройки; нечитаемое или неизвестное значение даёт значение по умолчанию, сбой чтения не бросается.
  Future<AppSettings> read();
  Future<void> writeTheme(ThemeChoice value);
  Future<void> writeTextSize(TextSizeChoice value);
  Future<void> writeHideAmounts(bool value);
}

/// `shared_preferences` (UserDefaults на iOS). Ключи с версией: переименование ключа это миграция (читается старый, пишется новый).
class PreferencesSettingsStore implements SettingsStore {
  static const String themeKey = 'settings_theme_v1';
  static const String textSizeKey = 'settings_text_size_v1';
  static const String hideAmountsKey = 'settings_hide_amounts_v1';

  @override
  Future<AppSettings> read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return AppSettings(
        theme: ThemeChoice.fromCode(_string(prefs, themeKey)),
        textSize: TextSizeChoice.fromCode(_string(prefs, textSizeKey)),
        // только «on» включает скрытие: нечитаемое значение даёт умолчание (суммы показаны)
        hideAmounts: _string(prefs, hideAmountsKey) == 'on',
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
}
