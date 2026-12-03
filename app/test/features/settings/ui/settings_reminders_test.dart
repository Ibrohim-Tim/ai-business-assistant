import 'package:app/core/notifications/reminder_scheduler.dart';
import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/memory_reminder_scheduler.dart';
import '../../../support/roboto.dart';
import 'settings_screen_test.dart' show openSettings;

// «Напоминания о сроках» (этап S4): выбор за сколько дней, разрешение системы, расписание следует за выбором.

Future<void> choose(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(const Key('setting-reminders')));
  await tester.tap(find.byKey(const Key('setting-reminders')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

Finder value(String text) => find.descendant(
  of: find.byKey(const Key('setting-reminders')),
  matching: find.text(text),
);

void main() {
  setUpAll(loadRoboto);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'по умолчанию выключены; лист предлагает четыре значения и поясняет время и суммы',
    (tester) async {
      await openSettings(tester, reminders: MemoryReminderScheduler());
      await tester.ensureVisible(find.byKey(const Key('setting-reminders')));
      expect(value('Выключены'), findsOneWidget);
      await tester.tap(find.byKey(const Key('setting-reminders')));
      await tester.pumpAndSettle();
      for (final v in ReminderChoice.values) {
        expect(find.byKey(Key('reminders-${v.name}')), findsOneWidget);
      }
      expect(find.textContaining('10:00 по Москве'), findsOneWidget);
    },
  );

  testWidgets(
    'включение просит разрешение, потом значение сохраняется и расписание ставится',
    (tester) async {
      final os = MemoryReminderScheduler();
      final store = MemorySettingsStore();
      await openSettings(tester, reminders: os, settings: SettingsCubit(store));
      await choose(tester, 'reminders-threeDays');
      expect(os.permissionRequests, 1);
      expect(value('За 3 дня'), findsOneWidget);
      expect((await store.read()).reminders, ReminderChoice.threeDays);
      expect(os.scheduled, isNotEmpty);
    },
  );

  testWidgets('система отказала: значение остаётся выключенным, объяснение', (
    tester,
  ) async {
    final os = MemoryReminderScheduler(permission: ReminderPermission.denied);
    final store = MemorySettingsStore();
    await openSettings(tester, reminders: os, settings: SettingsCubit(store));
    await choose(tester, 'reminders-oneDay');
    expect(value('Выключены'), findsOneWidget);
    expect((await store.read()).reminders, ReminderChoice.off);
    expect(
      find.textContaining('Разрешите их для приложения в настройках iPhone'),
      findsOneWidget,
    );
    expect(os.scheduled, isEmpty);
  });

  testWidgets(
    'на устройстве нет уведомлений: пояснение, значение не меняется',
    (tester) async {
      await openSettings(tester);
      await choose(tester, 'reminders-sevenDays');
      expect(value('Выключены'), findsOneWidget);
      expect(
        find.text('Напоминания недоступны на этом устройстве.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('выключение снимает напоминания, разрешение заново не просится', (
    tester,
  ) async {
    final os = MemoryReminderScheduler();
    await openSettings(
      tester,
      reminders: os,
      settings: SettingsCubit(
        MemorySettingsStore(),
        const AppSettings(reminders: ReminderChoice.threeDays),
      ),
    );
    await tester.pumpAndSettle();
    expect(os.scheduled, isNotEmpty);
    await choose(tester, 'reminders-off');
    expect(value('Выключены'), findsOneWidget);
    expect(os.scheduled, isEmpty);
    expect(os.permissionRequests, 0);
  });

  testWidgets('то же значение: ничего не просится', (tester) async {
    final os = MemoryReminderScheduler();
    await openSettings(tester, reminders: os);
    await choose(tester, 'reminders-off');
    expect(os.permissionRequests, 0);
  });

  testWidgets('поиск: «напоминания», «уведомления», «push» находят строку', (
    tester,
  ) async {
    await openSettings(tester);
    for (final q in ['напоминания', 'уведомления', 'push', 'сроки']) {
      await tester.enterText(find.byKey(const Key('settings-search')), q);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('setting-reminders')),
        findsOneWidget,
        reason: q,
      );
    }
  });

  testWidgets('читается «подпись, значение»', (tester) async {
    final handle = tester.ensureSemantics();
    await openSettings(tester, reminders: MemoryReminderScheduler());
    await tester.ensureVisible(find.byKey(const Key('setting-reminders')));
    expect(
      tester.getSemantics(find.byKey(const Key('setting-reminders'))).label,
      'Напоминания о сроках, Выключены',
    );
    handle.dispose();
  });
}
