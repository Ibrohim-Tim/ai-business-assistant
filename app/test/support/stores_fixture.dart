import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/stores/data/stores_api.dart';
import 'package:app/features/stores/data/stores_models.dart';
import 'package:mocktail/mocktail.dart';

class _StoresApi extends Mock implements StoresApi {}

const s1Id = '11111111-1111-4111-8111-111111111111';
const s2Id = '22222222-2222-4222-8222-222222222222';
const s3Id = '33333333-3333-4333-8333-333333333333';
const s4Id = '44444444-4444-4444-8444-444444444444';
const deptS1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
const deptO = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa3';

Map<String, Object?> _store(
  String id,
  String code,
  String name,
  int area, {
  String? closed,
}) => {
  'id': id,
  'code': code,
  'name': name,
  'address': 'ул. Тестовая, 1',
  'area_m2': area,
  'opened_on': '2025-01-01',
  'closed_on': closed,
  'status': closed == null ? 'open' : 'closed',
  'origin': 'invented',
};

final _s1 = _store(s1Id, 'S1', 'Магазин №1 (ул. Тестовая)', 100);
final _s2 = _store(
  s2Id,
  'S2',
  'Магазин №2 (ул. Выдуманная)',
  150,
  closed: '2026-05-31',
);

final _s3 = _store(s3Id, 'S3', 'Магазин №3 (пр. Образцовый)', 120);
final _s4 = _store(
  s4Id,
  'S4',
  'Магазин №4 (пер. Условный)',
  90,
  closed: '2025-12-31',
);

/// Справочники клиента; [storeCount] (1–4) задаёт число магазинов: первый работает, второй и четвёртый закрыты. Штат ([hasStaff]) без
/// явного значения есть у клиента с разбивкой (как до появления признака).
Map<String, Object?> dimensionsJson({
  bool hasSplit = true,
  int storeCount = 2,
  bool? hasStaff,
}) => {
  'has_split': hasSplit,
  'has_staff': hasStaff ?? hasSplit,
  'stores': hasSplit
      ? [_s1, _s2, _s3, _s4].take(storeCount).toList()
      : <Object?>[],
  'departments': hasSplit
      ? [
          {
            'id': deptS1,
            'code': 'S1',
            'kind': 'store',
            'name': 'Магазин S1',
            'store_id': s1Id,
            'origin': 'invented',
          },
          {
            'id': deptO,
            'code': 'O',
            'kind': 'office',
            'name': 'Офис',
            'store_id': null,
            'origin': 'invented',
          },
        ]
      : <Object?>[],
  'employees': <Object?>[],
};

Map<String, Object?> _row(
  Map<String, Object?> store,
  int revenue,
  int expenses,
  int employees,
) => {
  ...store,
  'revenue_kopecks': revenue,
  'expenses_kopecks': expenses,
  'profit_kopecks': revenue - expenses,
  'employees': employees,
};

/// Валовая прибыль (выдуманные числа): [bump] сдвигает выручку, чтобы у магазинов были разные значения.
Map<String, Object?> marginJson({
  int revenue = 500000000,
  int cost = 215000000,
  int noCost = 12000000,
  int suspect = 0,
  List<Map<String, Object?>> findings = const [],
  bool coverage = true,
}) {
  final profit = revenue - cost;
  return {
    'revenue_costed_kopecks': revenue,
    'cost_kopecks': cost,
    'gross_profit_kopecks': profit,
    'margin_bps': revenue > 0 ? (profit * 10000 / revenue).round() : null,
    'markup_bps': cost > 0 ? (profit * 10000 / cost).round() : null,
    'no_cost_revenue_kopecks': noCost,
    'suspect_revenue_kopecks': suspect,
    'findings': findings,
    'from': coverage ? '2026-01-01' : null,
    'to': coverage ? '2026-06-26' : null,
  };
}

Map<String, Object?> overviewJson(
  String range, {
  Set<String> storeIds = const {},
  bool withMargin = false,
  Set<String> marginStores = const {},
}) {
  final filtered = storeIds.isNotEmpty;
  final rows = [
    {
      ..._row(_s1, 600000000, 450000000, 6),
      'margin':
          withMargin && (marginStores.isEmpty || marginStores.contains(s1Id))
          ? marginJson(
              revenue: 500000000,
              cost: 215000000,
              noCost: 12000000,
              findings: [
                {
                  'kind': 'cost_above_price',
                  'lines': 3,
                  'amount_kopecks': 1240000,
                },
              ],
            )
          : null,
    },
    {
      ..._row(_s2, 400000000, 380000000, 0),
      'margin':
          withMargin && (marginStores.isEmpty || marginStores.contains(s2Id))
          ? marginJson(
              revenue: 300000000,
              cost: 150000000,
              noCost: 0,
              suspect: 500000,
              findings: [
                {
                  'kind': 'cost_probable_error',
                  'lines': 1,
                  'amount_kopecks': 4000000,
                },
              ],
            )
          : null,
    },
  ].where((r) => !filtered || storeIds.contains(r['id'])).toList();
  final margins = [
    for (final r in rows)
      if (r['margin'] != null) r['margin']! as Map<String, Object?>,
  ];
  final revenue = rows.fold<int>(
    0,
    (s, r) => s + (r['revenue_kopecks']! as int),
  );
  final expenses = rows.fold<int>(
    0,
    (s, r) => s + (r['expenses_kopecks']! as int),
  );
  final shared = !filtered ? 90000000 : 0;
  return {
    'as_of': '2026-12-14',
    'has_split': true,
    'range': range,
    'period': range == 'year' ? '2026' : range,
    'label': range == 'year'
        ? '2026 год'
        : range == 'month'
        ? 'Декабрь 2026'
        : 'Всё время',
    'from': '2026-01-01',
    'to': '2026-12-14',
    'partial': true,
    'stores': rows,
    'months': [
      {
        'month': '2026-01',
        'by_store': [
          if (!filtered || storeIds.contains(s1Id))
            {'store_id': s1Id, 'revenue_kopecks': 40000000},
          if (!filtered || storeIds.contains(s2Id))
            {'store_id': s2Id, 'revenue_kopecks': 30000000},
        ],
      },
      {
        'month': '2026-02',
        'by_store': [
          if (!filtered || storeIds.contains(s1Id))
            {'store_id': s1Id, 'revenue_kopecks': 55000000},
          if (!filtered || storeIds.contains(s2Id))
            {'store_id': s2Id, 'revenue_kopecks': 20000000},
        ],
      },
    ],
    'shared_expenses_kopecks': shared,
    'total': {
      'revenue_kopecks': revenue,
      'expenses_kopecks': expenses + shared,
      'profit_kopecks': revenue - expenses - shared,
    },
    'filtered': filtered,
    'margin': margins.isEmpty
        ? null
        : marginJson(
            revenue: margins.fold<int>(
              0,
              (s, m) => s + (m['revenue_costed_kopecks']! as int),
            ),
            cost: margins.fold<int>(
              0,
              (s, m) => s + (m['cost_kopecks']! as int),
            ),
            noCost: margins.fold<int>(
              0,
              (s, m) => s + (m['no_cost_revenue_kopecks']! as int),
            ),
            suspect: margins.fold<int>(
              0,
              (s, m) => s + (m['suspect_revenue_kopecks']! as int),
            ),
            findings: [
              for (final m in margins)
                ...(m['findings']! as List<Map<String, Object?>>),
            ],
          ),
    'origin': 'test',
  };
}

Map<String, Object?> storeJson(
  String id,
  String range, {
  bool withMargin = false,
  int cardNoCost = 12000000,
}) => {
  'as_of': '2026-12-14',
  'store': id == s1Id ? _s1 : _s2,
  'range': range,
  'period': '2026',
  'label': '2026 год',
  'from': '2026-01-01',
  'to': '2026-12-14',
  'partial': true,
  'revenue_kopecks': 600000000,
  'expenses_kopecks': 450000000,
  'profit_kopecks': 150000000,
  // закрытый магазин на конец периода без сотрудников: выручки на сотрудника нет
  'employees': id == s1Id ? 6 : 0,
  'margin': withMargin
      ? marginJson(
          noCost: cardNoCost,
          findings: [
            {'kind': 'cost_above_price', 'lines': 1, 'amount_kopecks': 200000},
          ],
        )
      : null,
  'margin_months': withMargin
      ? [
          {
            'month': '2026-02',
            ...marginJson(
              revenue: 200000000,
              cost: 90000000,
              noCost: 0,
              coverage: false,
            ),
          },
          {
            'month': '2026-03',
            ...marginJson(
              revenue: 300000000,
              cost: 125000000,
              noCost: 12000000,
              coverage: false,
            ),
          },
        ]
      : <Object?>[],
  'categories': [
    {
      'category': 'Закупка товара',
      'amount_kopecks': 300000000,
      'share_bps': 6667,
    },
    {'category': 'Аренда', 'amount_kopecks': 150000000, 'share_bps': 3333},
  ],
  'compare': {
    'revenue_per_m2_kopecks': 6000000,
    'avg_revenue_per_m2_kopecks': 5000000,
    'revenue_per_employee_kopecks': id == s1Id ? 100000000 : 0,
    'avg_revenue_per_employee_kopecks': 90000000,
    'stores_in_average': 2,
    'has_revenue_per_employee': id == s1Id,
  },
  'origin': 'test',
};

Map<String, Object?> _emp(
  String id,
  String name,
  String position,
  String dept,
  String deptName,
  int payroll, {
  String? fired,
}) => {
  'id': id,
  'name': name,
  'position': position,
  'department_id': dept,
  'department_name': deptName,
  'hired_on': '2025-01-01',
  'fired_on': fired,
  'payroll_kopecks': payroll,
  'origin': 'invented',
};

/// Ответ «Сотрудников», когда данных по сотрудникам нет: заглушка с текстом сервера (у торгующего бизнеса и у бизнеса без торговли разный).
Map<String, Object?> employeesPlaceholderJson({bool trading = true}) => {
  'as_of': null,
  'has_split': false,
  'period': '',
  'label': '',
  'sort': 'name',
  'payroll_kopecks': 0,
  'departments': <Object?>[],
  'employees': <Object?>[],
  'origin': 'test',
  'placeholder': {
    'title': 'Данных о сотрудниках пока нет',
    'text': trading
        ? 'Продажи по сотрудникам не загружены. Когда они появятся, здесь будет выручка по каждому.'
        : 'Когда они появятся, они будут здесь.',
  },
};

Map<String, Object?> employeesJson({
  String query = '',
  String? department,
  String sort = 'name',
}) {
  final all = [
    _emp('e1', 'Березин Алексей Андреевич', 'директор', deptO, 'Офис', 9000000),
    _emp(
      'e2',
      'Волков Борис Борисович',
      'заведующий',
      deptS1,
      'Магазин S1',
      7000000,
    ),
    _emp(
      'e3',
      'Громов Виктор Владимирович',
      'продавец-кассир',
      deptS1,
      'Магазин S1',
      4000000,
    ),
    _emp(
      'e4',
      'Дроздов Глеб Георгиевич',
      'продавец-кассир',
      deptS1,
      'Магазин S1',
      0,
      fired: '2026-12-05',
    ),
  ];
  var list = all.where((e) {
    final hay = '${e['name']} ${e['position']}'.toLowerCase();
    return (query.isEmpty || hay.contains(query.toLowerCase())) &&
        (department == null || e['department_id'] == department);
  }).toList();
  if (sort == 'payroll') {
    list.sort(
      (a, b) => (b['payroll_kopecks']! as int).compareTo(
        a['payroll_kopecks']! as int,
      ),
    );
  }
  final groups = <Map<String, Object?>>[];
  for (final d in [(deptS1, 'Магазин S1'), (deptO, 'Офис')]) {
    final members = list.where((e) => e['department_id'] == d.$1).toList();
    if (members.isEmpty) continue;
    groups.add({
      'department_id': d.$1,
      'name': d.$2,
      'kind': 'store',
      'count': members.length,
      'payroll_kopecks': members.fold<int>(
        0,
        (s, e) => s + (e['payroll_kopecks']! as int),
      ),
    });
  }
  list = list.toList();
  return {
    'as_of': '2026-12-14',
    'has_split': true,
    'period': '2026-12',
    'label': 'Декабрь 2026',
    'sort': sort,
    'payroll_kopecks': list.fold<int>(
      0,
      (s, e) => s + (e['payroll_kopecks']! as int),
    ),
    'departments': groups,
    'employees': list,
    'origin': 'test',
  };
}

/// Ответ сервера у клиента, чья выручка по магазинам взята из продаж баз (`method = sales`): расходов, прибыли, сотрудников, склада и офиса,
/// статей и сравнения нет; у второго магазина продажи кончаются раньше конца периода ([s2DataUntil]). Данные выдуманные.
Map<String, Object?> asSalesJson(
  Map<String, Object?> json, {
  String? s2DataUntil = '2026-06-20',
  bool withRegister = false,
}) {
  Map<String, Object?> row(Object? r) {
    final m = Map<String, Object?>.from(r! as Map<String, Object?>);
    m['expenses_kopecks'] = 0;
    m['profit_kopecks'] = 0;
    m['employees'] = 0;
    m['data_until'] = m['id'] == s2Id ? s2DataUntil : null;
    if (withRegister) m['register'] = registerJson(m['id']! as String);
    return m;
  }

  final out = {...json, 'method': 'sales', 'origin': 'sales'};
  if (json.containsKey('stores') && json['stores'] is List) {
    final isStoreList =
        (json['stores']! as List).isNotEmpty &&
        (json['stores']! as List).first is Map &&
        ((json['stores']! as List).first as Map).containsKey('revenue_kopecks');
    if (isStoreList) {
      out['stores'] = [for (final r in json['stores']! as List) row(r)];
      out['shared_expenses_kopecks'] = 0;
      out['total'] = {
        ...(json['total']! as Map<String, Object?>),
        'expenses_kopecks': 0,
        'profit_kopecks': 0,
      };
      if (withRegister) {
        final ids = [
          for (final r in json['stores']! as List) (r as Map)['id'] as String,
        ];
        int sum(String key) =>
            ids.fold<int>(0, (a, id) => a + (registerJson(id)[key]! as int));
        out['register'] = {
          'cash_kopecks': sum('cash_kopecks'),
          'card_kopecks': sum('card_kopecks'),
          'total_kopecks': sum('total_kopecks'),
        };
        out['months'] = [
          for (final m in (json['months'] as List? ?? const []))
            {
              ...(m as Map<String, Object?>),
              'by_store': [
                for (final p in m['by_store'] as List)
                  {
                    ...(p as Map<String, Object?>),
                    'register_kopecks': p['store_id'] == s1Id ? 60000000 : 0,
                  },
              ],
            },
        ];
      }
    }
  }
  if (json.containsKey('store') && json['store'] is Map) {
    out['expenses_kopecks'] = 0;
    out['profit_kopecks'] = 0;
    out['employees'] = 0;
    out['categories'] = <Object?>[];
    out['compare'] = <String, Object?>{};
    out['data_until'] = (json['store']! as Map)['id'] == s2Id
        ? s2DataUntil
        : null;
    if (withRegister) {
      final id = (json['store']! as Map)['id']! as String;
      out['register'] = registerJson(id);
      out['register_months'] = [
        {
          'month': '2026-05',
          'cash_kopecks': 100000000,
          'card_kopecks': 50000000,
          'total_kopecks': 150000000,
          'sales_missing': false,
        },
        {
          'month': '2026-06',
          'cash_kopecks': 200000000,
          'card_kopecks': 70000000,
          'total_kopecks': 270000000,
          'sales_missing': true,
        },
      ];
    }
  }
  return out;
}

/// Выручка магазина по кассе ОФД: у первого магазина продажи есть, у второго загружена только касса и она кончается раньше конца периода.
Map<String, Object?> registerJson(String storeId) => storeId == s1Id
    ? {
        'cash_kopecks': 380000000,
        'card_kopecks': 240000000,
        'total_kopecks': 620000000,
        'data_until': null,
        'sales_missing': false,
      }
    : {
        'cash_kopecks': 150000000,
        'card_kopecks': 100000000,
        'total_kopecks': 250000000,
        'data_until': '2026-06-25',
        'sales_missing': true,
      };

/// Подставной сервер «Магазинов»: ответы собраны так же, как у сервера; фильтр магазина читается из [scope], как это делает слой запросов.
class StoresFixture {
  StoresFixture({
    bool hasSplit = true,
    int storeCount = 2,
    StoreScope? scope,
    bool withMargin = false,
    int cardNoCost = 12000000,
    Set<String> marginStores = const {},
    bool sales = false,
    bool withRegister = false,
    bool? hasStaff,
    bool noEmployeeData = false,
    bool trading = true,
    String? salesDataUntil = '2026-06-20',
    void Function(Map<String, Object?> json)? spoilOverview,
    void Function(Map<String, Object?> json)? spoilStore,
  }) : scope = scope ?? StoreScope() {
    Map<String, Object?> wrap(
      Map<String, Object?> j, [
      void Function(Map<String, Object?> json)? spoil,
    ]) {
      final out = sales
          ? asSalesJson(
              j,
              s2DataUntil: salesDataUntil,
              withRegister: withRegister,
            )
          : j;
      spoil?.call(out);
      return out;
    }

    when(() => api.dimensions()).thenAnswer((_) async {
      dimensionsCalls++;
      final j = dimensionsJson(
        hasSplit: hasSplit,
        storeCount: storeCount,
        hasStaff: hasStaff ?? (hasSplit && !sales),
      );
      return Dimensions.fromJson(sales ? {...j, 'method': 'sales'} : j);
    });
    when(() => api.overview(any(), storeIds: any(named: 'storeIds')))
        .thenAnswer((call) async {
          final range = call.positionalArguments.single as String;
          final storeIds = call.namedArguments[#storeIds] as String?;
          overviews.add((range, storeIds));
          return StoresOverview.fromJson(
            wrap(
              overviewJson(
                range,
                storeIds: parseStoreIds(storeIds),
                withMargin: withMargin,
                marginStores: marginStores,
              ),
              spoilOverview,
            ),
          );
        });
    when(() => api.store(any(), any())).thenAnswer((call) async {
      final id = call.positionalArguments[0] as String;
      final range = call.positionalArguments[1] as String;
      cards.add((id, range));
      return StoreCard.fromJson(
        wrap(
          storeJson(id, range, withMargin: withMargin, cardNoCost: cardNoCost),
          spoilStore,
        ),
      );
    });
    when(
      () => api.employees(
        query: any(named: 'query'),
        departmentId: any(named: 'departmentId'),
        sort: any(named: 'sort'),
      ),
    ).thenAnswer((call) async {
      final q = call.namedArguments[#query] as String;
      final d = call.namedArguments[#departmentId] as String?;
      final s = call.namedArguments[#sort] as String;
      employeeCalls.add((q, d, s));
      if (noEmployeeData) {
        return EmployeesReport.fromJson(
          employeesPlaceholderJson(trading: trading),
        );
      }
      return EmployeesReport.fromJson(
        employeesJson(query: q, department: d, sort: s),
      );
    });
  }

  final StoreScope scope;
  final StoresApi api = _StoresApi();
  int dimensionsCalls = 0;
  final overviews = <(String, String?)>[];
  final cards = <(String, String)>[];
  final employeeCalls = <(String, String?, String)>[];
}
