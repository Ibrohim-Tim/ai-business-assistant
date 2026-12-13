import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/support/money_settings_checks.dart';
import '../app/shell_test.dart' show openTab, pumpShell;
import '../support/control_fixture.dart';
import '../support/debts_fixture.dart';
import '../support/expenses_fixture.dart';
import '../support/money_fixture.dart';
import '../support/roboto.dart';
import '../support/settings_fixture.dart';

// Шаги слоя симулятора для «Денег» и «Настроек» (`MoneySettingsDriver`, integration_test/support/money_settings_checks.dart) на тех же
// шагах, но на подставном сервере: три вида вердикта, масштабы 1.0, 2.0 и 3.12, ширина 402 и узкие 320. Ошибки помощников (искатель
// не построенной строки ленивого списка, нажатие мимо экрана) ловятся здесь, а не на симуляторе. Что тест не доказывает: настоящий сервер,
// шрифт SF и клавиатуру iOS.

const double _maxScale = 3.1176;

void main() {
  setUpAll(loadRoboto);

  for (final kind in MoneyCase.values) {
    for (final (size, scale) in [
      (const Size(402, 874), 1.0),
      (const Size(402, 874), 2.0),
      (const Size(402, 874), _maxScale),
      (const Size(320, 640), 1.0),
    ]) {
      testWidgets(
        '«Деньги»: ${kind.name}, ${size.width.toInt()} pt, масштаб $scale',
        (t) async {
          await pumpShell(
            t,
            money: MoneyFixture(kind: kind).api,
            expenses: ExpensesFixture(),
            control: ControlFixture(),
            size: size,
            textScale: scale,
          );
          await openTab(t, 'Ещё');
          final driver = MoneySettingsDriver(
            t,
            t.pumpAndSettle,
            width: size.width,
          );
          await driver.walkMoney();
          expect(t.takeException(), isNull);
        },
      );
    }
  }

  for (final scale in [1.0, 2.0, _maxScale]) {
    testWidgets('«Настройки» и скрытие сумм на «Долгах», масштаб $scale', (
      t,
    ) async {
      final store = MemorySettingsStore();
      final settings = SettingsCubit(store, const AppSettings());
      addTearDown(settings.close);
      await pumpShell(
        t,
        money: MoneyFixture().api,
        debts: DebtsFixture(),
        settingsFixture: SettingsFixture(),
        settings: settings,
        size: const Size(402, 874),
        textScale: scale,
      );
      await openTab(t, 'Ещё');
      final driver = MoneySettingsDriver(t, t.pumpAndSettle);
      await driver.walkSettings();
      expect(
        settings.state.hideAmounts,
        isFalse,
        reason: 'настройка возвращена',
      );
      expect(find.byKey(const Key('open-settings')), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
