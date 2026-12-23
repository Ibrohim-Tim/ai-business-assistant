import 'package:app/core/storage/settings_store.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:app/features/tax/data/tax_models.dart';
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

Future<StoresTaxDriver> pump(
  WidgetTester t, {
  StoreScope? scope,
  bool income = false,
  void Function(Map<String, Object?> json)? spoilOverview,
}) async {
  final s = scope ?? StoreScope();
  final stores = StoresFixture(scope: s, withMargin: true);
  final tax = TaxFixture(income: income, spoilOverview: spoilOverview);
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

  testWidgets(
    '«Налоги» на УСН «доходы»: ставка от доходов, без расходов и минимального налога',
    (t) async {
      final d = await pump(t, income: true);
      final overview = TaxOverview.fromJson(taxOverviewJson(income: true));
      expect(overview.incomeOnly, isTrue);
      await d.walkTaxOf(overview);
      expect(t.takeException(), isNull);
    },
  );

  // Шаг слоя не должен проходить мимо: эталон «доходов» с неверным числом или режимом обязан его уронить, даже когда приложение показывает
  // свои (правильные) цифры. Эталон портится в JSON, приложению подаётся исправная фикстура.
  Future<Object?> walkBroken(
    WidgetTester t,
    void Function(Map<String, Object?> json) spoil,
  ) async {
    final d = await pump(t, income: true);
    final json = taxOverviewJson(income: true);
    spoil(json);
    Object? caught;
    try {
      await d.walkTaxOf(TaxOverview.fromJson(json));
    } on Object catch (e) {
      caught = e;
    }
    t.takeException();
    return caught;
  }

  List<Map<String, Object?>> quartersOf(Map<String, Object?> json) =>
      (json['quarters']! as List<Object?>).cast<Map<String, Object?>>();

  testWidgets('шаг «доходов»: налог периода не по формуле ставка от доходов', (
    t,
  ) async {
    final caught = await walkBroken(
      t,
      (j) => quartersOf(j).first['tax_kopecks'] =
          (quartersOf(j).first['tax_kopecks']! as int) + 100,
    );
    expect(caught, isNotNull);
  });

  testWidgets('шаг «доходов»: «к уплате» не равно налогу', (t) async {
    final caught = await walkBroken(
      t,
      (j) => quartersOf(j).first['to_pay_kopecks'] =
          (quartersOf(j).first['to_pay_kopecks']! as int) + 100,
    );
    expect(caught, isNotNull);
  });

  testWidgets('шаг «доходов»: в эталоне появился минимальный налог', (t) async {
    final caught = await walkBroken(
      t,
      (j) => quartersOf(j).first['min_tax_kopecks'] = 1000,
    );
    expect(caught, isNotNull);
  });

  testWidgets('шаг «доходов»: в эталоне применён минимальный налог', (t) async {
    final caught = await walkBroken(
      t,
      (j) => quartersOf(j).first['min_applies'] = true,
    );
    expect(caught, isNotNull);
  });

  testWidgets('шаг «доходов»: эталон другого режима не проходит', (t) async {
    final caught = await walkBroken(
      t,
      (j) => j['profile'] = {
        'regime': 'usn_income_expense',
        'rate_bps': 100,
        'min_tax_bps': 100,
      },
    );
    expect(caught, isNotNull);
  });

  testWidgets('шаг «доходов»: другая ставка в эталоне, чем на экране', (
    t,
  ) async {
    final caught = await walkBroken(
      t,
      (j) => j['profile'] = {
        'regime': 'usn_income',
        'rate_bps': 600,
        'min_tax_bps': 0,
      },
    );
    expect(caught, isNotNull);
  });

  // Эталон и приложение показывают одно и то же искажённое число: тогда расхождение видит только проверка по формуле (налог периода равен
  // ставке от доходов нарастающим итогом, «к уплате» равно налогу). Искажён второй период, чтобы расчёт первого остался исправным.
  Future<Object?> walkConsistentlySpoiled(
    WidgetTester t,
    void Function(Map<String, Object?> second) spoil,
  ) async {
    void apply(Map<String, Object?> json) =>
        spoil((json['quarters']! as List<Object?>)[1]! as Map<String, Object?>);
    final d = await pump(t, income: true, spoilOverview: apply);
    final json = taxOverviewJson(income: true);
    apply(json);
    Object? caught;
    try {
      await d.walkTaxOf(TaxOverview.fromJson(json));
    } on Object catch (e) {
      caught = e;
    }
    t.takeException();
    return caught;
  }

  testWidgets('шаг «доходов»: копейки округляются вверх от половины', (
    t,
  ) async {
    // 123,50 ₽ при ставке 1% дают 1,235 ₽: до копейки 1,24 ₽ (вниз было бы 1,23 ₽)
    final caught = await walkConsistentlySpoiled(t, (q) {
      q['income_kopecks'] = 12350;
      q['base_kopecks'] = 12350;
      q['tax_kopecks'] = 124;
      q['to_pay_kopecks'] = 124;
    });
    expect(caught, isNull, reason: '$caught');
  });

  testWidgets('шаг «доходов»: одинаково искажённый налог ловится по формуле', (
    t,
  ) async {
    final caught = await walkConsistentlySpoiled(t, (q) {
      q['tax_kopecks'] = (q['tax_kopecks']! as int) + 100;
      q['to_pay_kopecks'] = q['tax_kopecks'];
    });
    expect(caught, isNotNull);
  });

  testWidgets(
    'шаг «доходов»: «к уплате» отличается от налога в обоих ответах',
    (t) async {
      final caught = await walkConsistentlySpoiled(t, (q) {
        q['to_pay_kopecks'] = (q['tax_kopecks']! as int) + 100;
      });
      expect(caught, isNotNull);
    },
  );
}
