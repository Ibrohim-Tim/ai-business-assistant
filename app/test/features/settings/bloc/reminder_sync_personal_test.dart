import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/deadlines/data/deadlines_models.dart';
import 'package:app/features/settings/bloc/reminder_prefs_cubit.dart';
import 'package:app/features/settings/bloc/reminder_sync.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:app/features/settings/data/reminder_prefs.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/clock_fixture.dart';
import '../../../support/deadlines_fixture.dart';
import '../../../support/memory_reminder_scheduler.dart';
import '../../../support/reminder_messages_fixture.dart';

// Пересчёт расписания с личными настройками: смена выбора, общий выключен, удаление осиротевших, пустой ответ данных.

final String first = deadlineKey(
  'Платежи контрагентам',
  CalendarDate(2026, 10, 6),
);
final String second = deadlineKey(
  'РСВ и 6-НДФЛ за 9 месяцев',
  CalendarDate(2026, 10, 26),
);

void main() {
  late DeadlinesFixture d;
  late ReminderMessagesFixture rm;
  late MemoryReminderScheduler os;
  late SettingsCubit settings;
  late AuthCubit auth;
  late ReminderPrefsCubit prefs;
  late MemoryReminderPrefsStore store;
  late ReminderSync sync;

  Future<void> setUpSync({
    ReminderChoice choice = ReminderChoice.threeDays,
    Map<String, PersonalReminder> initial = const {},
  }) async {
    final f = AuthFixture(faceId: false);
    f.now = testNow;
    d = DeadlinesFixture();
    rm = ReminderMessagesFixture(d);
    os = MemoryReminderScheduler();
    settings = SettingsCubit(
      MemorySettingsStore(),
      AppSettings(reminders: choice),
    );
    store = MemoryReminderPrefsStore(initial);
    prefs = ReminderPrefsCubit(store);
    await prefs.load();
    auth = f.cubit();
    addTearDown(auth.close);
    addTearDown(settings.close);
    addTearDown(prefs.close);
    await auth.start();
    await auth.submitPin(testPin);
    sync = ReminderSync(
      auth: auth,
      settings: settings,
      messages: rm.api,
      prefs: prefs,
      scheduler: os,
      clock: testClock,
    );
    addTearDown(sync.dispose);
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  test(
    'смена личного выбора пересчитывает расписание без перезапуска',
    () async {
      await setUpSync();
      sync.start();
      await settle();
      expect(os.scheduled, hasLength(2));
      await prefs.set(first, const PersonalReminder.off());
      await settle();
      expect(os.scheduled, hasLength(1));
      expect(os.scheduled.single.title, 'РСВ и 6-НДФЛ за 9 месяцев');
      await prefs.set(first, null);
      await settle();
      expect(os.scheduled, hasLength(2));
    },
  );

  test(
    'общий выключен, личное «включено»: ставится только этот срок',
    () async {
      await setUpSync(
        choice: ReminderChoice.off,
        initial: {second: const PersonalReminder.on(1)},
      );
      sync.start();
      await settle();
      expect(os.scheduled, hasLength(1));
      expect(os.scheduled.single.title, 'РСВ и 6-НДФЛ за 9 месяцев');
      expect(os.cancels, 0);
    },
  );

  test('общий выключен и личных «включено» нет: всё снято', () async {
    await setUpSync(
      choice: ReminderChoice.off,
      initial: {first: const PersonalReminder.off()},
    );
    sync.start();
    await settle();
    expect(os.scheduled, isEmpty);
    expect(os.cancels, greaterThan(0));
  });

  test(
    'личное «включено» снято при выключенном общем: напоминаний не остаётся',
    () async {
      await setUpSync(
        choice: ReminderChoice.off,
        initial: {first: const PersonalReminder.on(3)},
      );
      sync.start();
      await settle();
      expect(os.scheduled, hasLength(1));
      await prefs.set(first, const PersonalReminder.off());
      await settle();
      expect(os.scheduled, isEmpty);
    },
  );

  test('срок исчез из данных: личная запись удаляется при пересчёте', () async {
    final gone = deadlineKey('Старый срок', CalendarDate(2026, 10, 3));
    await setUpSync(
      initial: {
        first: const PersonalReminder.on(1),
        gone: const PersonalReminder.off(),
      },
    );
    sync.start();
    await settle();
    expect(prefs.state.keys, [first]);
    expect(store.value.keys, [first]);
  });

  test('срок переехал на другую дату: запись прежней даты удаляется, новая идёт «как в настройках»', () async {
    final oldDate = deadlineKey(
      'Платежи контрагентам',
      CalendarDate(2026, 10, 1),
    );
    await setUpSync(initial: {oldDate: const PersonalReminder.off()});
    sync.start();
    await settle();
    expect(prefs.state, isEmpty);
    expect(
      os.scheduled,
      hasLength(2),
      reason: 'новый срок напоминает по общему выбору',
    );
  });

  test('данные пришли пустыми: личные записи не стираются', () async {
    await setUpSync(initial: {first: const PersonalReminder.on(1)});
    d.returns(DeadlinesReport(asOf: deadlinesAsOf, items: const []));
    sync.start();
    await settle();
    expect(prefs.state, {first: const PersonalReminder.on(1)});
  });

  test('ошибка данных: записи остаются, расписание прежнее', () async {
    await setUpSync(initial: {first: const PersonalReminder.on(1)});
    d.throws(Exception('нет связи'));
    sync.start();
    await settle();
    expect(prefs.state, {first: const PersonalReminder.on(1)});
    expect(os.schedules, 0);
  });
}
