import 'package:app/core/storage/settings_store.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/support/stores_tax_checks.dart';
import '../app/shell_test.dart' show openTab, pumpShell;
import '../support/auth_fixture.dart';
import '../support/overview_fixture.dart';
import '../support/roboto.dart';
import '../support/stores_fixture.dart';
import '../support/tax_fixture.dart';

// Шаги слоя симулятора для «Магазинов», карточки магазина, «Сотрудников» и «Налогов» (`StoresTaxDriver`,
// integration_test/support/stores_tax_checks.dart) на тех же шагах, но на подставном сервере, только масштаб 1.0. Эталонные числа и подписи
// ([DemoFacts]) собраны из тех же подставных ответов, что отдаёт сервер экрану, поэтому тест ловит ошибки помощников (искатель, нажатие
// мимо экрана, неверное ожидание), а не расхождение настоящего сервера с экраном: оно проверяется на симуляторе.

final AppClock decemberClock = AppClock(() => DateTime.utc(2026, 12, 14, 9));

DemoFacts facts() {
  final dims = dimensionsJson();
  return DemoFacts.fromJson({
    'dimensions': dims,
    'stores_overview': overviewJson('year', withMargin: true),
    'stores_part': overviewJson('year', storeIds: {s1Id}, withMargin: true),
    'store_first': storeJson(s1Id, 'year', withMargin: true),
    'employees': employeesJson(),
    'tax_overview': taxOverviewJson(),
  });
}

Future<StoresTaxDriver> pump(WidgetTester t, {StoreScope? scope}) async {
  final s = scope ?? StoreScope();
  final stores = StoresFixture(scope: s, withMargin: true);
  final tax = TaxFixture();
  await pumpShell(
    t,
    authFixture: AuthFixture(hasTaxProfile: true),
    overview: OverviewFixture(),
    stores: stores.api,
    storeScope: s,
    storeFilter: MemoryStoreFilterStore(),
    tax: tax.api,
    messages: tax.messages,
    settings: SettingsCubit(MemorySettingsStore(), const AppSettings()),
    clock: decemberClock,
  );
  await openTab(t, 'Ещё');
  return StoresTaxDriver(t, t.pumpAndSettle, facts: facts());
}

void main() {
  setUpAll(loadRoboto);

  testWidgets('«Магазины»: строки, итог и столбики сверены с ответом', (
    t,
  ) async {
    final d = await pump(t);
    await d.walkStores(facts());
    expect(t.takeException(), isNull);
  });

  testWidgets('плашка на «Магазинах»: набор без последнего и возврат', (
    t,
  ) async {
    final scope = StoreScope();
    final d = await pump(t, scope: scope);
    await d.walkStores(facts());
    await d.walkStoresFilter(facts());
    expect(scope.ids, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('карточка магазина: цифры, статьи расходов, сравнение', (
    t,
  ) async {
    final d = await pump(t);
    await d.walkStores(facts());
    await d.walkStoreCard(facts());
    expect(t.takeException(), isNull);
  });

  testWidgets('«Сотрудники»: ФОТ, отделы, строки, поиск, фильтр', (t) async {
    final d = await pump(t);
    await d.walkEmployees(facts());
    expect(t.takeException(), isNull);
  });

  testWidgets('«Налоги»: платёж, УСН по периодам, оценка, расчёт', (t) async {
    final d = await pump(t);
    await d.walkTax(facts());
    expect(t.takeException(), isNull);
  });

  testWidgets('«Налоги» не зависят от выбора набора магазинов', (t) async {
    final scope = StoreScope();
    final d = await pump(t, scope: scope);
    await d.walkTaxIgnoresStoreSelection(facts());
    expect(scope.ids, isEmpty);
    expect(t.takeException(), isNull);
  });
}
