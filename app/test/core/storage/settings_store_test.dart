import 'package:app/core/storage/settings_store.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late PreferencesSettingsStore store;

  setUp(() => store = PreferencesSettingsStore());

  void seed(Map<String, Object> values) =>
      SharedPreferences.setMockInitialValues(values);

  group('значения по умолчанию', () {
    test('первый запуск: тема и размер текста как в системе', () async {
      seed({});
      final s = await store.read();
      expect(s, AppSettings.defaults);
      expect(s.theme, ThemeChoice.system);
      expect(s.textSize, TextSizeChoice.system);
      expect(s.theme.mode, ThemeMode.system);
    });

    test('неизвестное значение читается как значение по умолчанию', () async {
      seed({
        PreferencesSettingsStore.themeKey: 'sepia',
        PreferencesSettingsStore.textSizeKey: 'huge',
      });
      expect(await store.read(), AppSettings.defaults);
    });

    test(
      'значение не строки (запись другой версии) не роняет чтение',
      () async {
        seed({
          PreferencesSettingsStore.themeKey: 3,
          PreferencesSettingsStore.textSizeKey: true,
        });
        expect(await store.read(), AppSettings.defaults);
      },
    );

    test('одно значение неверно, другое читается', () async {
      seed({
        PreferencesSettingsStore.themeKey: 'dark',
        PreferencesSettingsStore.textSizeKey: 'huge',
      });
      expect(await store.read(), const AppSettings(theme: ThemeChoice.dark));
    });
  });

  group('Скрывать суммы', () {
    test('по умолчанию суммы показаны', () async {
      seed({});
      expect((await store.read()).hideAmounts, isFalse);
    });

    test(
      'включено только значением «on»; мусор и чужой тип — показаны',
      () async {
        for (final raw in <Object>['off', 'ON', 'true', '1', '', 7, true]) {
          seed({PreferencesSettingsStore.hideAmountsKey: raw});
          expect((await store.read()).hideAmounts, isFalse, reason: '$raw');
        }
        seed({PreferencesSettingsStore.hideAmountsKey: 'on'});
        expect((await store.read()).hideAmounts, isTrue);
      },
    );

    test('значение переживает чтение заново, ключ с версией', () async {
      seed({});
      await store.writeHideAmounts(true);
      expect((await PreferencesSettingsStore().read()).hideAmounts, isTrue);
      await store.writeHideAmounts(false);
      expect((await PreferencesSettingsStore().read()).hideAmounts, isFalse);
      expect(
        PreferencesSettingsStore.hideAmountsKey,
        'settings_hide_amounts_v1',
      );
    });

    test('другие значения не затрагиваются записью', () async {
      seed({});
      await store.writeTheme(ThemeChoice.dark);
      await store.writeHideAmounts(true);
      final s = await store.read();
      expect(s.theme, ThemeChoice.dark);
      expect(s.hideAmounts, isTrue);
    });
  });

  group('Напоминания о сроках', () {
    test('по умолчанию выключены; мусор и чужой тип — выключены', () async {
      seed({});
      expect((await store.read()).reminders, ReminderChoice.off);
      for (final raw in <Object>['2', '30', 'on', '', 3, true]) {
        seed({PreferencesSettingsStore.remindersKey: raw});
        expect(
          (await store.read()).reminders,
          ReminderChoice.off,
          reason: '$raw',
        );
      }
    });

    test('каждое значение переживает чтение заново', () async {
      for (final v in ReminderChoice.values) {
        seed({});
        await store.writeReminders(v);
        expect((await PreferencesSettingsStore().read()).reminders, v);
      }
      expect(PreferencesSettingsStore.remindersKey, 'settings_reminders_v1');
    });

    test('коды и дни закрытого списка не меняются', () {
      expect(
        {for (final v in ReminderChoice.values) v.code: v.days},
        {'off': 0, '1': 1, '3': 3, '7': 7},
      );
      expect(ReminderChoice.off.enabled, isFalse);
      expect(ReminderChoice.oneDay.enabled, isTrue);
    });
  });

  group('запись и чтение', () {
    test('каждое значение тем и размеров переживает чтение заново', () async {
      for (final t in ThemeChoice.values) {
        for (final z in TextSizeChoice.values) {
          seed({});
          await store.writeTheme(t);
          await store.writeTextSize(z);
          expect(
            await PreferencesSettingsStore().read(),
            AppSettings(theme: t, textSize: z),
          );
        }
      }
    });

    test('повреждённый ключ перезаписывается следующей записью', () async {
      seed({PreferencesSettingsStore.themeKey: 'sepia'});
      await store.writeTheme(ThemeChoice.light);
      expect((await store.read()).theme, ThemeChoice.light);
    });

    test('в хранилище лежат закрытые коды, а не названия подписей', () async {
      seed({});
      await store.writeTheme(ThemeChoice.dark);
      await store.writeTextSize(TextSizeChoice.largest);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('settings_theme_v1'), 'dark');
      expect(prefs.getString('settings_text_size_v1'), 'largest');
      expect(prefs.getKeys(), {'settings_theme_v1', 'settings_text_size_v1'});
    });
  });

  group('закрытые списки', () {
    test('коды уникальны и не меняются между версиями', () {
      expect(ThemeChoice.values.map((v) => v.code), [
        'system',
        'light',
        'dark',
      ]);
      expect(TextSizeChoice.values.map((v) => v.code), [
        'system',
        'larger',
        'largest',
      ]);
    });

    test('множители размера текста: 1,0, 1,15, 1,3', () {
      expect(TextSizeChoice.values.map((v) => v.factor), [1.0, 1.15, 1.3]);
    });

    test('режимы темы соответствуют выбору', () {
      expect(ThemeChoice.light.mode, ThemeMode.light);
      expect(ThemeChoice.dark.mode, ThemeMode.dark);
    });
  });

  test('хранилище в памяти считает записи и применяет значения', () async {
    final m = MemorySettingsStore();
    await m.writeTheme(ThemeChoice.dark);
    await m.writeTextSize(TextSizeChoice.larger);
    expect(m.writes, 2);
    expect(
      await m.read(),
      const AppSettings(
        theme: ThemeChoice.dark,
        textSize: TextSizeChoice.larger,
      ),
    );
  });
}
