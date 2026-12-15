import 'package:app/core/notifications/reminder_scheduler.dart';
import 'package:app/core/storage/settings_store.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../integration_test/support/ui_pack_checks.dart';
import '../app/shell_test.dart' show openTab, pumpShell;
import '../support/auth_fixture.dart';
import '../support/debts_fixture.dart';
import '../support/memory_reminder_scheduler.dart';
import '../support/overview_fixture.dart';
import '../support/roboto.dart';
import '../support/stores_fixture.dart' show StoresFixture;
import '../support/tax_fixture.dart';

// Шаги слоя симулятора для пакета правок интерфейса (`UiPackDriver`, integration_test/support/ui_pack_checks.dart) на тех же шагах, но на
// подставном сервере и только на масштабе 1.0: календарь с выбором напоминания (все три дня, планировщик в памяти), «Ещё N» и «вверх» в
// «Долгах», закреплённая «назад», плашка магазинов. Ошибки помощников (искатель, нажатие мимо экрана) ловятся здесь, а не на симуляторе.
// Что тест не доказывает: настоящий сервер, шрифт SF, системное окно разрешения на уведомления.

final AppClock decemberClock = AppClock(() => DateTime.utc(2026, 12, 14, 9));

void main() {
  setUpAll(loadRoboto);

  testWidgets(
    'календарь: сетка, дата, карточка, выбор напоминания, фильтр, «Ещё N», «назад» и «вверх»',
    (t) async {
      final tax = TaxFixture();
      await pumpShell(
        t,
        authFixture: AuthFixture(hasTaxProfile: true),
        tax: tax.api,
        messages: tax.messages,
        settings: SettingsCubit(MemorySettingsStore(), const AppSettings()),
        reminders: MemoryReminderScheduler(
          permission: ReminderPermission.granted,
        ),
        clock: decemberClock,
      );
      await openTab(t, 'Ещё');
      await UiPackDriver(
        t,
        t.pumpAndSettle,
        grantsPermission: true,
        strict: true,
      ).walkCalendar();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'календарь без разрешения: меню напоминания открывается, выбирается «Как в настройках»',
    (t) async {
      final tax = TaxFixture();
      await pumpShell(
        t,
        authFixture: AuthFixture(hasTaxProfile: true),
        tax: tax.api,
        messages: tax.messages,
        settings: SettingsCubit(MemorySettingsStore(), const AppSettings()),
        clock: decemberClock,
      );
      await openTab(t, 'Ещё');
      await UiPackDriver(t, t.pumpAndSettle, strict: true).walkCalendar();
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('«Долги»: «Ещё N контрагентов», «назад» и «вверх»', (t) async {
    final f = DebtsFixture()..overviewReturns(overviewJson(more: 2));
    await pumpShell(t, debts: f, size: const Size(402, 340));
    await openTab(t, 'Ещё');
    when(
      () => f.api.overview(
        any(),
        limit: any(named: 'limit'),
        offset: any(named: 'offset', that: greaterThan(0)),
      ),
    ).thenAnswer(
      (_) async => overviewOf(
        overviewJson(
          items: [itemJson('Покупатель 005', 5), itemJson('Покупатель 006', 6)],
          more: 0,
        ),
      ),
    );
    await UiPackDriver(
      t,
      t.pumpAndSettle,
      strict: true,
      requireUp: true,
    ).walkDebtsMore();
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'плашка: открыть, снять магазин, «Готово», вернуть «Все магазины»',
    (t) async {
      final scope = StoreScope();
      final stores = StoresFixture(scope: scope);
      await pumpShell(
        t,
        overview: OverviewFixture(),
        stores: stores.api,
        storeScope: scope,
        storeFilter: MemoryStoreFilterStore(),
      );
      await UiPackDriver(
        t,
        t.pumpAndSettle,
      ).walkStorePlate(expectPresent: true);
      expect(scope.ids, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('плашки нет у клиента без разбивки', (t) async {
    await pumpShell(
      t,
      stores: StoresFixture(hasSplit: false).api,
      storeFilter: MemoryStoreFilterStore(),
    );
    await UiPackDriver(t, t.pumpAndSettle).walkStorePlate(expectPresent: false);
  });
}
