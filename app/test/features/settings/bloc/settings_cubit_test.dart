import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:flutter_test/flutter_test.dart';

class _FailingStore extends MemorySettingsStore {
  @override
  Future<void> writeTheme(ThemeChoice value) async => throw StateError('диск');
}

class _FailingHideStore extends MemorySettingsStore {
  @override
  Future<void> writeHideAmounts(bool value) async => throw StateError('диск');
}

void main() {
  test('restore читает сохранённые значения до первого кадра', () async {
    final store = MemorySettingsStore(
      const AppSettings(
        theme: ThemeChoice.dark,
        textSize: TextSizeChoice.larger,
      ),
    );
    final cubit = await SettingsCubit.restore(store);
    addTearDown(cubit.close);
    expect(cubit.state.theme, ThemeChoice.dark);
    expect(cubit.state.textSize, TextSizeChoice.larger);
  });

  test('смена применяется сразу, потом записывается', () async {
    final store = MemorySettingsStore();
    final cubit = SettingsCubit(store);
    addTearDown(cubit.close);
    final f = cubit.setTheme(ThemeChoice.dark);
    expect(cubit.state.theme, ThemeChoice.dark, reason: 'до записи');
    await f;
    expect((await store.read()).theme, ThemeChoice.dark);
  });

  test('то же значение второй раз не пишется', () async {
    final store = MemorySettingsStore();
    final cubit = SettingsCubit(store);
    addTearDown(cubit.close);
    await cubit.setTextSize(TextSizeChoice.largest);
    await cubit.setTextSize(TextSizeChoice.largest);
    await cubit.setTheme(ThemeChoice.system);
    expect(store.writes, 1);
  });

  test('сбой записи значение не откатывает', () async {
    final cubit = SettingsCubit(_FailingStore());
    addTearDown(cubit.close);
    await cubit.setTheme(ThemeChoice.light);
    expect(cubit.state.theme, ThemeChoice.light);
  });

  test(
    '«Скрывать суммы»: применяется сразу, пишется один раз, повтор не пишет',
    () async {
      final store = MemorySettingsStore();
      final cubit = SettingsCubit(store);
      addTearDown(cubit.close);
      final f = cubit.setHideAmounts(true);
      expect(cubit.state.hideAmounts, isTrue, reason: 'до записи');
      await f;
      await cubit.setHideAmounts(true);
      expect(store.writes, 1);
      expect((await store.read()).hideAmounts, isTrue);
      await cubit.setHideAmounts(false);
      expect(cubit.state.hideAmounts, isFalse);
    },
  );

  test(
    '«Скрывать суммы»: restore читает сохранённое, сбой записи не откатывает',
    () async {
      final cubit = await SettingsCubit.restore(
        MemorySettingsStore(const AppSettings(hideAmounts: true)),
      );
      addTearDown(cubit.close);
      expect(cubit.state.hideAmounts, isTrue);
      final failing = SettingsCubit(_FailingHideStore());
      addTearDown(failing.close);
      await failing.setHideAmounts(true);
      expect(failing.state.hideAmounts, isTrue);
    },
  );

  test('напоминания: применяются сразу, пишутся один раз', () async {
    final store = MemorySettingsStore();
    final cubit = SettingsCubit(store);
    addTearDown(cubit.close);
    final f = cubit.setReminders(ReminderChoice.threeDays);
    expect(cubit.state.reminders, ReminderChoice.threeDays);
    await f;
    await cubit.setReminders(ReminderChoice.threeDays);
    expect(store.writes, 1);
    expect((await store.read()).reminders, ReminderChoice.threeDays);
  });

  test('тема и размер независимы', () async {
    final cubit = SettingsCubit(MemorySettingsStore());
    addTearDown(cubit.close);
    await cubit.setTheme(ThemeChoice.dark);
    await cubit.setTextSize(TextSizeChoice.larger);
    expect(
      cubit.state,
      const AppSettings(
        theme: ThemeChoice.dark,
        textSize: TextSizeChoice.larger,
      ),
    );
  });
}
