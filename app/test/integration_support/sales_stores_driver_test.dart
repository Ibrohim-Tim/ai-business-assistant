import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/control/data/control_models.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/stores/data/stores_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../integration_test/support/sales_stores_checks.dart';
import '../app/shell_test.dart' show openTab, pumpShell;
import '../support/auth_fixture.dart';
import '../support/control_fixture.dart';
import '../support/overview_fixture.dart';
import '../support/roboto.dart';
import '../support/stores_fixture.dart';

// Шаги слоя симулятора для «Магазинов», карточки магазина, находок сверок продаж и «Качества данных» в режиме продаж баз (`SalesStoresDriver`,
// integration_test/support/sales_stores_checks.dart) на подставном сервере, только масштаб 1.0. Эталон ([SalesFacts]) собран из тех же подставных
// ответов, что отдаёт сервер экрану: тест ловит ошибки помощников (искатель, нажатие мимо экрана, неверное ожидание), а не расхождение настоящего
// сервера с экраном: оно проверяется на симуляторе.

const _recon = 'sales_recon|network|2026-07';
const _gap = 'sales_source_gap|B|2026-09-10';

Map<String, Object?> _finding(
  String id,
  String key,
  String importance,
  String title,
  String headline, {
  bool full = false,
}) => {
  'id': id,
  'key': key,
  'importance': importance,
  'title': title,
  'headline': headline,
  'facts': full
      ? [
          {'label': 'Месяц', 'value': 'июль 2026'},
          {'label': 'Продажи по базам магазинов', 'value': '2 550 000 ₽'},
          {'label': 'Выручка в учёте', 'value': '2 500 000 ₽'},
        ]
      : null,
  'chart': null,
  'question': 'Чем объясняется разница между продажами и выручкой в учёте?',
  'status': 'open',
  'as_of': '2026-09-29',
};

Map<String, Object?> findingsListJson() => {
  'as_of': '2026-09-29',
  'counts': {'important': 1, 'attention': 1, 'info': 0},
  'findings': [
    _finding(
      'sales_recon',
      _recon,
      'important',
      'Выручка в учёте и продажи магазинов',
      'Июль 2026: продажи по базам больше выручки в учёте на 50 000 ₽ (2%)',
    ),
    _finding(
      'sales_source_gap',
      _gap,
      'attention',
      'База магазина отстаёт от учёта',
      '«Магазин Б»: продажи по 10 сентября 2026 года, выручка в учёте по 29 сентября 2026 года',
    ),
  ],
  'resolved_count': 0,
  'resolved': <Object>[],
};

Map<String, Object?> detailJson(int i) => i == 1
    ? _finding(
        'sales_recon',
        _recon,
        'important',
        'Выручка в учёте и продажи магазинов',
        'Июль 2026: продажи по базам больше выручки в учёте на 50 000 ₽ (2%)',
        full: true,
      )
    : {
        ..._finding(
          'sales_source_gap',
          _gap,
          'attention',
          'База магазина отстаёт от учёта',
          '«Магазин Б»: продажи по 10 сентября 2026 года, выручка в учёте по 29 сентября 2026 года',
          full: true,
        ),
        'facts': [
          {'label': 'Магазин', 'value': 'Магазин Б'},
          {'label': 'Отставание', 'value': '19 дней'},
        ],
      };

Map<String, Object?> qualityJsonSales() => {
  'updated_at': '2026-09-29',
  'source': '',
  'period': {'from': '2025-01-01', 'to': '2026-09-29'},
  'coverage': <Object>[],
  'checks': [
    {
      'id': 'sales_source_a',
      'label': 'Продажи магазина «Магазин А»',
      'result': 'ok',
      'detail': 'Продажи с 1 декабря 2024 года по 29 сентября 2026 года',
    },
    {
      'id': 'sales_source_b',
      'label': 'Продажи магазина «Магазин Б»',
      'result': 'issues',
      'detail': 'Продажи с 1 декабря 2024 года по 10 сентября 2026 года',
    },
    {
      'id': 'sales_recon',
      'label': 'Продажи магазинов и выручка в учёте',
      'result': 'issues',
      'detail': 'Сверено месяцев: 20, расхождений: 2',
    },
  ],
  'manual': {'checked': 0, 'total': 2},
};

Map<String, Object?> salesOverview() =>
    asSalesJson(overviewJson('year', withMargin: true));
Map<String, Object?> salesStore() =>
    asSalesJson(storeJson(s2Id, 'year', withMargin: true));

SalesFacts facts({
  void Function(Map<String, Object?> overview)? spoilOverview,
  void Function(Map<String, Object?> store)? spoilStore,
  void Function(Map<String, Object?> detail)? spoilDetail,
  void Function(Map<String, Object?> quality)? spoilQuality,
}) {
  final overview = salesOverview();
  final store = salesStore();
  final quality = qualityJsonSales();
  final detail = detailJson(1);
  spoilOverview?.call(overview);
  spoilStore?.call(store);
  spoilQuality?.call(quality);
  spoilDetail?.call(detail);
  return SalesFacts(
    overview: StoresOverview.fromJson(overview),
    store: StoreCard.fromJson(store),
    findings: ControlList.fromJson(findingsListJson()),
    details: [
      ControlFinding.fromJson(detail),
      ControlFinding.fromJson(detailJson(2)),
    ],
    quality: ControlQuality.fromJson(quality),
  );
}

Future<SalesStoresDriver> pump(
  WidgetTester t, {
  bool sales = true,
  String? salesDataUntil = '2026-06-20',
  void Function(Map<String, Object?> json)? spoilOverview,
  void Function(Map<String, Object?> json)? spoilStore,
  void Function(Map<String, Object?> json)? spoilList,
  void Function(Map<String, Object?> json)? spoilDetail,
  void Function(Map<String, Object?> json)? spoilQuality,
}) async {
  final scope = StoreScope();
  final stores = StoresFixture(
    scope: scope,
    withMargin: true,
    sales: sales,
    salesDataUntil: salesDataUntil,
    spoilOverview: spoilOverview,
    spoilStore: spoilStore,
  );
  Map<String, Object?> spoiled(
    Map<String, Object?> json,
    void Function(Map<String, Object?> json)? spoil,
  ) {
    spoil?.call(json);
    return json;
  }

  final control = ControlFixture()
    ..listReturns(ControlList.fromJson(spoiled(findingsListJson(), spoilList)))
    ..qualityReturns(
      ControlQuality.fromJson(spoiled(qualityJsonSales(), spoilQuality)),
    );
  when(() => control.api.finding(_recon)).thenAnswer(
    (_) async => ControlFinding.fromJson(spoiled(detailJson(1), spoilDetail)),
  );
  when(() => control.api.finding(_gap))
      .thenAnswer((_) async => ControlFinding.fromJson(detailJson(2)));
  await pumpShell(
    t,
    authFixture: AuthFixture(),
    overview: OverviewFixture(),
    stores: stores.api,
    storeScope: scope,
    storeFilter: MemoryStoreFilterStore(),
    control: control,
    settings: SettingsCubit(MemorySettingsStore(), const AppSettings()),
  );
  await openTab(t, 'Ещё');
  return SalesStoresDriver(t, t.pumpAndSettle);
}

void main() {
  setUpAll(loadRoboto);

  testWidgets(
    '«Магазины» в режиме продаж: строки, «Данные до», итог, прибыль',
    (t) async {
      final d = await pump(t);
      await d.walkSalesStores(facts());
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'карточка магазина в режиме продаж: выручка, «Данные до», прибыль',
    (t) async {
      final d = await pump(t);
      await d.walkSalesStores(facts());
      await d.walkSalesStoreCard(facts());
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('«Контроль»: находки сверок продаж и «Качество данных»', (
    t,
  ) async {
    final d = await pump(t);
    await d.walkSalesControl(facts());
    expect(t.takeException(), isNull);
  });

  // Шаг не должен проходить мимо: неверный эталон обязан его уронить, даже когда приложение показывает свои (правильные) числа.
  Future<Object?> broken(
    WidgetTester t,
    Future<void> Function(SalesStoresDriver d) walk,
  ) async {
    final d = await pump(t);
    Object? caught;
    try {
      await walk(d);
    } on Object catch (e) {
      caught = e;
    }
    t.takeException();
    return caught;
  }

  testWidgets(
    'шаг «Магазинов»: эталон с другой выручкой магазина не проходит',
    (t) async {
      final f = facts(
        spoilOverview: (j) {
          final rows = j['stores']! as List;
          (rows.first as Map<String, Object?>)['revenue_kopecks'] =
              ((rows.first as Map<String, Object?>)['revenue_kopecks']!
                  as int) +
              1;
        },
      );
      expect(await broken(t, (d) => d.walkSalesStores(f)), isNotNull);
    },
  );

  testWidgets('шаг «Магазинов»: эталон не в режиме продаж не проходит', (
    t,
  ) async {
    final f = facts(spoilOverview: (j) => j['method'] = 'allocated');
    expect(await broken(t, (d) => d.walkSalesStores(f)), isNotNull);
  });

  testWidgets(
    'шаг «Магазинов»: в эталоне нет магазина с «Данные до» — не проходит',
    (t) async {
      final f = facts(
        spoilOverview: (j) {
          for (final r in j['stores']! as List) {
            (r as Map<String, Object?>)['data_until'] = null;
          }
        },
      );
      expect(await broken(t, (d) => d.walkSalesStores(f)), isNotNull);
    },
  );

  testWidgets(
    'шаг «Магазинов»: приложение без «Данные до» при эталоне с ними не проходит',
    (t) async {
      final d = await pump(t);
      final f = facts(
        spoilOverview: (j) {
          for (final r in j['stores']! as List) {
            (r as Map<String, Object?>)['data_until'] = '2026-08-01';
          }
        },
      );
      Object? caught;
      try {
        await d.walkSalesStores(f);
      } on Object catch (e) {
        caught = e;
      }
      t.takeException();
      expect(caught, isNotNull);
    },
  );

  testWidgets('шаг карточки: эталон с другой датой «Данные до» не проходит', (
    t,
  ) async {
    final f = facts(spoilStore: (j) => j['data_until'] = '2026-08-01');
    expect(
      await broken(t, (d) async {
        await d.walkSalesStores(facts());
        await d.walkSalesStoreCard(f);
      }),
      isNotNull,
    );
  });

  testWidgets('шаг «Контроля»: эталон с другим фактом находки не проходит', (
    t,
  ) async {
    final f = facts(
      spoilDetail: (j) => (j['facts']! as List)[1] = {
        'label': 'Продажи по базам магазинов',
        'value': '2 550 001 ₽',
      },
    );
    expect(await broken(t, (d) => d.walkSalesControl(f)), isNotNull);
  });

  testWidgets(
    'шаг «Контроля»: эталон с другим пояснением проверки не проходит',
    (t) async {
      final f = facts(
        spoilQuality: (j) =>
            ((j['checks']! as List)[1] as Map<String, Object?>)['detail'] =
                'Продажи с 1 декабря 2024 года',
      );
      expect(await broken(t, (d) => d.walkSalesControl(f)), isNotNull);
    },
  );

  testWidgets('шаг «Контроля»: эталон без находок сверок продаж не проходит', (
    t,
  ) async {
    final f = SalesFacts(
      overview: facts().overview,
      store: facts().store,
      findings: ControlList.fromJson({
        ...findingsListJson(),
        'findings': <Object>[],
      }),
      details: const [],
      quality: facts().quality,
    );
    expect(await broken(t, (d) => d.walkSalesControl(f)), isNotNull);
  });

  // Шаги от проходов мимо (каждая проверка шага хотя бы одним искажением): приложению подаётся искажённый ответ, эталон исправный.
  Future<void> rejects(
    WidgetTester t,
    Future<void> Function(SalesStoresDriver d) walk, {
    void Function(Map<String, Object?> json)? spoilOverview,
    void Function(Map<String, Object?> json)? spoilStore,
    void Function(Map<String, Object?> json)? spoilList,
    void Function(Map<String, Object?> json)? spoilDetail,
    void Function(Map<String, Object?> json)? spoilQuality,
    bool sales = true,
    String? salesDataUntil = '2026-06-20',
  }) async {
    final d = await pump(
      t,
      sales: sales,
      salesDataUntil: salesDataUntil,
      spoilOverview: spoilOverview,
      spoilStore: spoilStore,
      spoilList: spoilList,
      spoilDetail: spoilDetail,
      spoilQuality: spoilQuality,
    );
    Object? caught;
    try {
      await walk(d);
    } on Object catch (e) {
      caught = e;
    }
    t.takeException();
    expect(caught, isNotNull, reason: 'шаг должен был упасть');
  }

  Map<String, Object?> row(Map<String, Object?> json, int i) =>
      (json['stores']! as List)[i] as Map<String, Object?>;

  testWidgets('шаг «Магазинов»: приложение не в режиме продаж не проходит', (
    t,
  ) async {
    await rejects(t, (d) => d.walkSalesStores(facts()), sales: false);
  });

  testWidgets(
    'шаг «Магазинов»: ни у эталона, ни у приложения нет «Данные до»',
    (t) async {
      await rejects(
        t,
        (d) => d.walkSalesStores(
          facts(
            spoilOverview: (j) {
              for (final r in j['stores']! as List) {
                (r as Map<String, Object?>)['data_until'] = null;
              }
            },
          ),
        ),
        salesDataUntil: null,
      );
    },
  );

  testWidgets('шаг «Магазинов»: приложение показывает другую выручку строки', (
    t,
  ) async {
    await rejects(
      t,
      (d) => d.walkSalesStores(facts()),
      spoilOverview: (j) => row(j, 0)['revenue_kopecks'] =
          (row(j, 0)['revenue_kopecks']! as int) + 10000,
    );
  });

  testWidgets('шаг «Магазинов»: приложение показывает другое название', (
    t,
  ) async {
    await rejects(
      t,
      (d) => d.walkSalesStores(facts()),
      spoilOverview: (j) => row(j, 0)['name'] = 'Другое название',
    );
  });

  testWidgets('шаг «Магазинов»: приложение показывает другой итог выручки', (
    t,
  ) async {
    await rejects(
      t,
      (d) => d.walkSalesStores(facts()),
      spoilOverview: (j) {
        final total = j['total']! as Map<String, Object?>;
        total['revenue_kopecks'] = (total['revenue_kopecks']! as int) + 10000;
      },
    );
  });

  testWidgets('шаг «Магазинов»: валовая прибыль эталона не сходится', (
    t,
  ) async {
    final f = facts(
      spoilOverview: (j) {
        final m = j['margin']! as Map<String, Object?>;
        m['gross_profit_kopecks'] = (m['gross_profit_kopecks']! as int) + 1;
      },
    );
    await rejects(t, (d) => d.walkSalesStores(f));
  });

  testWidgets(
    'шаг «Магазинов»: приложение показывает другую прибыль второго магазина',
    (t) async {
      await rejects(
        t,
        (d) => d.walkSalesStores(facts()),
        spoilOverview: (j) {
          final m = row(j, 1)['margin']! as Map<String, Object?>;
          m['gross_profit_kopecks'] =
              (m['gross_profit_kopecks']! as int) + 10000;
          m['revenue_costed_kopecks'] =
              (m['revenue_costed_kopecks']! as int) + 10000;
        },
      );
    },
  );

  testWidgets('шаг карточки: эталон не в режиме продаж', (t) async {
    final f = facts(spoilStore: (j) => j['method'] = 'allocated');
    await rejects(t, (d) async {
      await d.walkSalesStores(facts());
      await d.walkSalesStoreCard(f);
    });
  });

  testWidgets('шаг карточки: приложение показывает другую выручку', (t) async {
    await rejects(
      t,
      (d) async {
        await d.walkSalesStores(facts());
        await d.walkSalesStoreCard(facts());
      },
      spoilStore: (j) =>
          j['revenue_kopecks'] = (j['revenue_kopecks']! as int) + 10000,
    );
  });

  testWidgets('шаг карточки: валовая прибыль эталона не сходится', (t) async {
    final f = facts(
      spoilStore: (j) {
        final m = j['margin']! as Map<String, Object?>;
        m['gross_profit_kopecks'] = (m['gross_profit_kopecks']! as int) + 1;
      },
    );
    await rejects(t, (d) async {
      await d.walkSalesStores(facts());
      await d.walkSalesStoreCard(f);
    });
  });

  testWidgets(
    'шаг «Контроля»: приложение показывает другой заголовок находки',
    (t) async {
      await rejects(
        t,
        (d) => d.walkSalesControl(facts()),
        spoilList: (j) =>
            ((j['findings']! as List).first as Map<String, Object?>)['title'] =
                'Другой заголовок',
      );
    },
  );

  testWidgets(
    'шаг «Контроля»: приложение показывает другое главное число находки',
    (t) async {
      await rejects(
        t,
        (d) => d.walkSalesControl(facts()),
        spoilList: (j) =>
            ((j['findings']! as List)[1] as Map<String, Object?>)['headline'] =
                'Другое число',
      );
    },
  );

  testWidgets('шаг «Контроля»: приложение показывает другой вопрос', (t) async {
    await rejects(
      t,
      (d) => d.walkSalesControl(facts()),
      spoilDetail: (j) => j['question'] = 'Другой вопрос?',
    );
  });

  testWidgets('шаг «Контроля»: приложение показывает другую подпись проверки', (
    t,
  ) async {
    await rejects(
      t,
      (d) => d.walkSalesControl(facts()),
      spoilQuality: (j) =>
          ((j['checks']! as List).first as Map<String, Object?>)['label'] =
              'Другая подпись',
    );
  });

  testWidgets('шаг «Контроля»: в эталоне нет проверок продаж', (t) async {
    final f = facts(spoilQuality: (j) => j['checks'] = <Object?>[]);
    await rejects(t, (d) => d.walkSalesControl(f));
  });

  testWidgets('шаг «Контроля»: находок целиком больше, чем в списке', (
    t,
  ) async {
    final base = facts();
    final f = SalesFacts(
      overview: base.overview,
      store: base.store,
      findings: base.findings,
      details: [...base.details, base.details.first],
      quality: base.quality,
    );
    await rejects(t, (d) => d.walkSalesControl(f));
  });
}
