import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/settings/bloc/reminder_prefs_cubit.dart';
import 'package:app/features/settings/data/reminder_prefs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Личные настройки напоминаний: запись значения, ключ срока, хранилище устройства, пересчёт и удаление осиротевших записей.

const key1 = 'deadline.due|Единый налоговый платёж|2026-12-28';
const key2 = 'deadline.due|Аванс по УСН|2027-04-28';

void main() {
  group('значение', () {
    test('кодирование и чтение', () {
      expect(PersonalReminder.encode(const PersonalReminder.off()), 'off');
      expect(PersonalReminder.encode(const PersonalReminder.on(3)), 'on:3');
      expect(PersonalReminder.decode('off'), const PersonalReminder.off());
      expect(PersonalReminder.decode('on:1'), const PersonalReminder.on(1));
      expect(PersonalReminder.decode('on:0'), const PersonalReminder.on(0));
    });

    test('нечитаемое значение даёт null (срок идёт «как в настройках»)', () {
      for (final bad in [null, 5, 'on:7', 'on:', 'on:x', 'ON:3', 'выкл', '']) {
        expect(PersonalReminder.decode(bad), isNull, reason: '$bad');
      }
    });

    test('допустимые варианты: за 1 день, за 3 дня, в день срока', () {
      expect(PersonalReminder.choices, [1, 3, 0]);
    });
  });

  test('ключ срока: название и день; другая дата даёт другой ключ', () {
    expect(
      deadlineKey('Единый налоговый платёж', CalendarDate(2026, 12, 28)),
      key1,
    );
    expect(deadlineKey('Аванс по УСН', CalendarDate(2027, 4, 8)), isNot(key2));
    expect(
      deadlineKey('Аванс по УСН', CalendarDate(2027, 4, 8)),
      'deadline.due|Аванс по УСН|2027-04-08',
    );
  });

  group('хранилище устройства', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('пусто → пустой словарь; запись и чтение возвращают то же', () async {
      final s = SharedPrefsReminderPrefsStore();
      expect(await s.read(), isEmpty);
      await s.write({
        key1: const PersonalReminder.on(1),
        key2: const PersonalReminder.off(),
      });
      expect(await s.read(), {
        key1: const PersonalReminder.on(1),
        key2: const PersonalReminder.off(),
      });
    });

    test('пустой словарь удаляет ключ', () async {
      final s = SharedPrefsReminderPrefsStore();
      await s.write({key1: const PersonalReminder.off()});
      await s.write({});
      expect(
        (await SharedPreferences.getInstance()).containsKey(reminderPrefsKey),
        isFalse,
      );
    });

    test('испорченная запись и нечитаемые значения пропускаются', () async {
      SharedPreferences.setMockInitialValues({reminderPrefsKey: '{не json'});
      expect(await SharedPrefsReminderPrefsStore().read(), isEmpty);
      SharedPreferences.setMockInitialValues({reminderPrefsKey: '[1,2]'});
      expect(await SharedPrefsReminderPrefsStore().read(), isEmpty);
      SharedPreferences.setMockInitialValues({
        reminderPrefsKey: '{"$key1":"on:3","$key2":"сломано"}',
      });
      expect(await SharedPrefsReminderPrefsStore().read(), {
        key1: const PersonalReminder.on(3),
      });
    });
  });

  group('ReminderPrefsCubit', () {
    test('читает сохранённое при загрузке', () async {
      final store = MemoryReminderPrefsStore({
        key1: const PersonalReminder.on(0),
      });
      final c = ReminderPrefsCubit(store);
      addTearDown(c.close);
      expect(c.state, isEmpty);
      await c.load();
      expect(c.state, {key1: const PersonalReminder.on(0)});
    });

    test('set пишет на устройство; null возвращает «как в настройках»; тот же выбор ничего не пишет', () async {
      final store = MemoryReminderPrefsStore();
      final c = ReminderPrefsCubit(store);
      addTearDown(c.close);
      await c.set(key1, const PersonalReminder.on(3));
      expect(store.value, {key1: const PersonalReminder.on(3)});
      expect(store.writes, 1);
      await c.set(key1, const PersonalReminder.on(3));
      expect(store.writes, 1, reason: 'без изменений записи нет');
      await c.set(key1, const PersonalReminder.off());
      expect(c.state[key1], const PersonalReminder.off());
      await c.set(key1, null);
      expect(c.state, isEmpty);
      expect(store.value, isEmpty);
      await c.set(key2, null);
      expect(store.writes, 3, reason: 'снять то, чего нет, не пишет');
    });

    test(
      'prune удаляет записи сроков, которых нет в данных, остальные оставляет',
      () async {
        final store = MemoryReminderPrefsStore({
          key1: const PersonalReminder.on(1),
          key2: const PersonalReminder.off(),
        });
        final c = ReminderPrefsCubit(store);
        addTearDown(c.close);
        await c.load();
        await c.prune({key1});
        expect(c.state, {key1: const PersonalReminder.on(1)});
        expect(store.value, {key1: const PersonalReminder.on(1)});
        final writes = store.writes;
        await c.prune({key1, 'другой'});
        expect(store.writes, writes, reason: 'нечего удалять: записи нет');
      },
    );

    test('после закрытия load ничего не выдаёт', () async {
      final c = ReminderPrefsCubit(
        MemoryReminderPrefsStore({key1: const PersonalReminder.off()}),
      );
      await c.close();
      await c.load();
      expect(c.state, isEmpty);
    });
  });
}
