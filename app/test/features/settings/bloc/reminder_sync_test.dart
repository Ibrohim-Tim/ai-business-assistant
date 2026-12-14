import 'dart:async';

import 'package:app/core/network/api_error.dart';
import 'package:app/core/notifications/reminder_scheduler.dart';
import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/control/data/control_models.dart' show Importance;
import 'package:app/features/messages/data/messages_models.dart';
import 'package:app/features/settings/bloc/reminder_sync.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/clock_fixture.dart';
import '../../../support/deadlines_fixture.dart';
import '../../../support/memory_reminder_scheduler.dart';
import '../../../support/reminder_messages_fixture.dart';

// Согласие расписания напоминаний с входом, настройками и данными. Система подменена, время по часам фикстуры.

void main() {
  setUpAll(() => registerFallbackValue(''));

  late AuthFixture f;
  late DeadlinesFixture d;
  late ReminderMessagesFixture rm;
  late MemoryReminderScheduler os;
  late SettingsCubit settings;
  late AuthCubit auth;
  late ReminderSync sync;

  Future<void> setUpSync({
    ReminderChoice choice = ReminderChoice.threeDays,
    bool hide = false,
    bool login = true,
  }) async {
    f = AuthFixture(faceId: false);
    f.now = testNow;
    d = DeadlinesFixture();
    rm = ReminderMessagesFixture(d);
    os = MemoryReminderScheduler();
    settings = SettingsCubit(
      MemorySettingsStore(),
      AppSettings(reminders: choice, hideAmounts: hide),
    );
    auth = f.cubit();
    addTearDown(auth.close);
    addTearDown(settings.close);
    await auth.start();
    if (login) await auth.submitPin(testPin);
    sync = ReminderSync(
      auth: auth,
      settings: settings,
      messages: rm.api,
      scheduler: os,
      clock: testClock,
    );
    addTearDown(sync.dispose);
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  test(
    'вход выполнен и напоминания включены: расписание поставлено по срокам',
    () async {
      await setUpSync();
      sync.start();
      await settle();
      expect(os.schedules, 1);
      expect(os.scheduled, hasLength(2));
      expect(os.scheduled.first.title, 'Платежи контрагентам');
    },
  );

  test('сроки приходят сообщениями экрана «deadlines», все сразу', () async {
    await setUpSync();
    sync.start();
    await settle();
    expect(rm.screens, [('deadlines', true)]);
  });

  test(
    'сообщение без даты или без названия напоминанием не становится',
    () async {
      await setUpSync();
      when(
        () => rm.api.screen(
          any(),
          period: any(named: 'period'),
          all: any(named: 'all'),
        ),
      ).thenAnswer(
        (_) async => ScreenMessages(
          items: [
            ScreenMessage(
              id: 'deadline.due',
              key: 'k1',
              importance: Importance.info,
              text: 'без даты',
              title: 'Без даты',
            ),
            ScreenMessage(
              id: 'deadline.due',
              key: 'k2',
              importance: Importance.info,
              text: 'без названия',
              dueDate: CalendarDate(2026, 12, 20),
            ),
            ScreenMessage(
              id: 'deadline.due',
              key: 'k3',
              importance: Importance.attention,
              text: 'Налог: срок 20 декабря',
              title: 'Налог',
              dueDate: CalendarDate(2026, 12, 20),
              amountKopecks: 5000,
            ),
          ],
          more: 0,
        ),
      );
      sync.start();
      await settle();
      expect(os.scheduled, hasLength(1));
      expect(os.scheduled.single.title, 'Налог');
      expect(os.scheduled.single.body, contains('20'));
    },
  );

  test(
    'без реестра (сборка без MessagesApi) расписание не меняется и не падает',
    () async {
      await setUpSync();
      final bare = ReminderSync(
        auth: auth,
        settings: settings,
        messages: null,
        scheduler: os,
        clock: testClock,
      );
      addTearDown(bare.dispose);
      await bare.sync();
      expect(os.schedules, 0);
    },
  );

  test(
    'выключены: ничего не запрашивается, свои напоминания снимаются',
    () async {
      await setUpSync(choice: ReminderChoice.off);
      sync.start();
      await settle();
      verifyNever(d.api.deadlines);
      expect(os.schedules, 0);
      expect(os.cancels, 1, reason: 'при запуске свои напоминания сняты');
      await sync.sync();
      expect(os.cancels, 2);
    },
  );

  test('смена числа дней пересчитывает расписание', () async {
    await setUpSync();
    sync.start();
    await settle();
    await settings.setReminders(ReminderChoice.sevenDays);
    await settle();
    expect(os.schedules, 2);
    // за 7 дней срок 6 октября (29 сентября) уже прошёл, остаётся срок 26 октября (19 октября, 10:00 по Москве)
    expect(os.scheduled, hasLength(1));
    expect(
      os.scheduled.single.fireAtUtcMs,
      DateTime.utc(2026, 10, 19, 7).millisecondsSinceEpoch,
    );
  });

  test('выключение снимает напоминания', () async {
    await setUpSync();
    sync.start();
    await settle();
    await settings.setReminders(ReminderChoice.off);
    await settle();
    expect(os.scheduled, isEmpty);
    expect(os.cancels, 1);
  });

  test('«Скрывать суммы» пересчитывает расписание без сумм', () async {
    await setUpSync();
    sync.start();
    await settle();
    expect(os.scheduled.first.body, contains('₽'));
    await settings.setHideAmounts(true);
    await settle();
    expect(os.scheduled.first.body, isNot(contains('₽')));
    expect(os.schedules, 2);
  });

  test('другие настройки расписание не трогают', () async {
    await setUpSync();
    sync.start();
    await settle();
    await settings.setTheme(ThemeChoice.dark);
    await settle();
    expect(os.schedules, 1);
  });

  test('конец сессии (код активации) снимает все напоминания', () async {
    await setUpSync();
    sync.start();
    await settle();
    expect(os.scheduled, isNotEmpty);
    // экран блокировки → «Забыли код?» стирает данные входа и ведёт на код активации
    auth.onAppPaused();
    f.now = testNow.add(const Duration(minutes: 10));
    auth.onAppReturning();
    await auth.forgotPin();
    await settle();
    expect(os.scheduled, isEmpty);
    expect(os.cancels, 1);
  });

  test('блокировка по таймеру напоминания не снимает', () async {
    await setUpSync();
    sync.start();
    await settle();
    auth.onAppPaused();
    f.now = testNow.add(const Duration(minutes: 10));
    auth.onAppReturning();
    await settle();
    expect(auth.state, isA<AuthLocked>());
    expect(os.cancels, 0);
    expect(os.scheduled, isNotEmpty);
  });

  test('без входа сроки не запрашиваются', () async {
    await setUpSync(login: false);
    sync.start();
    await sync.sync();
    verifyNever(d.api.deadlines);
    expect(os.schedules, 0);
  });

  test('сбой запроса оставляет прежнее расписание', () async {
    await setUpSync();
    sync.start();
    await settle();
    d.throws(const ApiNetworkError());
    await sync.sync();
    expect(os.scheduled, hasLength(2));
    expect(os.cancels, 0);
  });

  test('закрытие доступа не ломает и ничего не меняет', () async {
    await setUpSync();
    sync.start();
    await settle();
    d.throws(const ApiSubscriptionInactive());
    await sync.sync();
    expect(os.scheduled, hasLength(2));
  });

  test(
    'частые вызовы схлопываются: после текущего ровно один повторный',
    () async {
      await setUpSync();
      final gate = Completer<void>();
      when(d.api.deadlines).thenAnswer((_) async {
        await gate.future;
        return sampleDeadlines();
      });
      final a = sync.sync();
      final b = sync.sync();
      final c = sync.sync();
      gate.complete();
      await Future.wait([a, b, c]);
      expect(verify(d.api.deadlines).callCount, 2);
    },
  );

  test('повторный start ничего не удваивает', () async {
    await setUpSync();
    sync.start();
    sync.start();
    await settle();
    expect(os.schedules, 1);
  });

  test('разрешение просится у системы', () async {
    await setUpSync();
    expect(await sync.requestPermission(), ReminderPermission.granted);
    expect(os.permissionRequests, 1);
  });
}
