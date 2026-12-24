import 'dart:convert';

import 'package:app/app/ui/detail_page.dart' show DetailCard;
import 'package:app/core/format/money.dart' show formatWholeRubles;
import 'package:app/features/stores/data/stores_models.dart';
import 'package:app/features/tax/data/tax_models.dart';
import 'package:app/features/tax/domain/tax_view.dart' show formatRate;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ui_pack_checks.dart';

/// Ответы API для демо-клиента с разбивкой по магазинам и налоговым профилем, в том виде, как их отдаёт сервер. На симуляторе их
/// собирает запускатель до начала слоя (`run_all.sh`, команда хоста `facts`, сверка внутренних связей до копейки в
/// `tools/demo_facts.py`), в виджет-тесте они берутся из подставного сервера. Шаги ниже сверяют экраны с этими числами и подписями,
/// а не с «экран открылся».
class DemoFacts {
  DemoFacts({
    required this.dimensions,
    required this.overview,
    required this.part,
    required this.store,
    required this.employees,
    required this.tax,
  });

  /// Справочники: магазины в порядке строк плашки.
  final Dimensions dimensions;

  /// «Магазины» за год без фильтра («Все магазины»).
  final StoresOverview overview;

  /// То же при выборе всех магазинов, кроме последнего по справочнику.
  final StoresOverview part;

  /// Карточка первого магазина за год.
  final StoreCard store;

  /// Сотрудники, сортировка по имени, без поиска и отдела.
  final EmployeesReport employees;

  /// «Налоги»: ближайший платёж, УСН по периодам, оценка за год.
  final TaxOverview tax;

  static const names = [
    'dimensions',
    'stores_overview',
    'stores_part',
    'store_first',
    'employees',
    'tax_overview',
  ];

  static Map<String, dynamic> _obj(String name, String answer) {
    final text = answer.startsWith('ok ') ? answer.substring(3) : answer;
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw FormatException('факты «$name»: ответ хоста не объект');
    }
    return decoded;
  }

  /// [call] — запрос к хосту: `facts <имя>` возвращает `ok <json>`.
  static Future<DemoFacts> load(Future<String> Function(String) call) async {
    final raw = <String, Map<String, dynamic>>{};
    for (final n in names) {
      raw[n] = _obj(n, await call('facts $n'));
    }
    return DemoFacts.fromJson(raw);
  }

  factory DemoFacts.fromJson(Map<String, Map<String, dynamic>> raw) =>
      DemoFacts(
        dimensions: Dimensions.fromJson(raw['dimensions']!),
        overview: StoresOverview.fromJson(raw['stores_overview']!),
        part: StoresOverview.fromJson(raw['stores_part']!),
        store: StoreCard.fromJson(raw['store_first']!),
        employees: EmployeesReport.fromJson(raw['employees']!),
        tax: TaxOverview.fromJson(raw['tax_overview']!),
      );
}

String _r(int kopecks) => formatWholeRubles(kopecks);

/// Шаги слоя симулятора для «Магазинов», карточки магазина, «Сотрудников» и «Налогов» демо-клиента с разбивкой: подписи и суммы
/// сверяются с ответами API ([DemoFacts]). Те же шаги идут без симулятора в `test/integration_support/stores_tax_driver_test.dart`
/// на подставном сервере. Только масштаб 1.0 (решение владельца: крупный шрифт для новых экранов не делается).
class StoresTaxDriver extends UiPackDriver {
  /// Сколько раз шаги этого помощника меняют набор магазинов: [walkStoresFilter] и [walkTaxIgnoresStoreSelection] по два (снять, вернуть).
  static const filterChanges = 4;

  /// Строки для журнала слоя (без имён и сумм): что шаги действительно выполнили.
  final List<String> notes = [];

  StoresTaxDriver(super.tester, super.settle, {super.width, this.facts});

  final DemoFacts? facts;

  /// Тексты `Text` внутри виджета с ключом или найденного искателем.
  List<String> textsIn(Finder root) => [
    for (final t in tester.widgetList<Text>(
      find.descendant(of: root, matching: find.byType(Text)),
    ))
      t.data ?? t.textSpan?.toPlainText() ?? '',
  ];

  Finder cardTitled(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(DetailCard));

  /// Блок «Итог…» на «Магазинах»: подписи и суммы в нём равны [revenue], [expenses], [profit] (и [shared] у «Итога по компании»).
  void expectTotals(
    String title, {
    required int revenue,
    required int expenses,
    required int profit,
    int? shared,
  }) {
    final texts = textsIn(cardTitled(title));
    expect(texts, contains('Выручка'), reason: 'блок «$title»');
    expect(texts, contains(_r(revenue)), reason: 'выручка в блоке «$title»');
    expect(texts, contains(_r(expenses)), reason: 'расходы в блоке «$title»');
    expect(texts, contains(_r(profit)), reason: 'прибыль в блоке «$title»');
    if (shared == null) {
      expect(texts, isNot(contains('Склад и офис')), reason: 'блок «$title»');
    } else {
      expect(texts, contains('Склад и офис'), reason: 'блок «$title»');
      expect(texts, contains(_r(shared)), reason: 'склад и офис «$title»');
    }
  }

  /// «Ещё» → «Магазины»: четыре магазина демо с названиями, выручкой, расходами, прибылью и числом сотрудников, итог по компании, столбики по
  /// месяцам; в итоге сумма строк равна итогу до копейки (проверено и запускателем).
  Future<void> walkStores(DemoFacts f) async {
    await tap(key('open-stores'), name: 'строка «Магазины» в «Ещё»');
    await show(key('stores-bars'), name: 'столбики выручки по месяцам');
    expect(tester.takeException(), isNull);
    final rows = f.overview.stores;
    expect(
      rows.length,
      f.dimensions.stores.length,
      reason: 'в ответе «Магазинов» все магазины справочника',
    );
    expect(
      rows.fold<int>(0, (s, r) => s + r.revenue),
      f.overview.totalRevenue,
      reason: 'сумма выручки магазинов равна итогу по компании до копейки',
    );
    for (final s in rows) {
      final row = key('store-${s.info.code}');
      await show(row, name: 'строка магазина ${s.info.code}');
      final texts = textsIn(row);
      expect(texts, contains(s.info.name), reason: 'название ${s.info.code}');
      expect(
        texts,
        contains(_r(s.revenue)),
        reason: 'выручка ${s.info.code}: $texts',
      );
      expect(texts, contains('Расходы ${_r(s.expenses)}'));
      expect(texts, contains('Прибыль ${_r(s.profit)}'));
      expect(
        texts.any((t) => t.endsWith('сотрудников: ${s.employees}')),
        isTrue,
        reason: 'сотрудников у ${s.info.code}: $texts',
      );
    }
    await show(find.text('Итог по компании'), name: 'итог по компании');
    expectTotals(
      'Итог по компании',
      revenue: f.overview.totalRevenue,
      expenses: f.overview.totalExpenses,
      profit: f.overview.totalProfit,
      shared: f.overview.shared,
    );
    expect(
      f.overview.totalProfit,
      f.overview.totalRevenue - f.overview.totalExpenses,
      reason: 'прибыль итога = выручка − расходы',
    );
    await expectMarginOverview(f);
    expect(tester.takeException(), isNull);
  }

  /// Доли в десятых долях процента, как их пишет сервер в базисных пунктах: 5670 → «56,7%». Своя запись, не код приложения.
  static String percentOf(int bps) {
    final tenths = (bps + 5) ~/ 10;
    return '${tenths ~/ 10},${tenths % 10}%';
  }

  /// Строка «Маржа …, наценка …» блока «Валовая прибыль»: числа сервера или «нет данных», когда базы для процента нет.
  static String marginLine(MarginView v) =>
      'Маржа ${v.marginBps == null ? 'нет данных' : percentOf(v.marginBps!)}, '
      'наценка ${v.markupBps == null ? 'нет данных' : percentOf(v.markupBps!)}';

  /// Блок «Валовая прибыль» на «Магазинах»: у обогащённого демо свёртка продаж есть (`seeddemo --enrich`), поэтому блок обязателен. Прибыль и
  /// проценты каждого магазина и итога равны ответу API, прибыль итога равна сумме магазинов и «выручка с себестоимостью − себестоимость».
  Future<void> expectMarginOverview(DemoFacts f) =>
      expectMarginOverviewOf(f.overview);

  /// То же по ответу «Магазинов» [overview] (для клиента без обогащённого демо, например в режиме продаж баз).
  Future<void> expectMarginOverviewOf(StoresOverview overview) async {
    final m = overview.margin;
    expect(
      m,
      isNotNull,
      reason: 'у демо после seeddemo --enrich есть свёртка продаж: блок «Валовая прибыль» обязателен',
    );
    await show(find.text('Валовая прибыль'), name: 'блок «Валовая прибыль»');
    expect(
      m!.grossProfit,
      m.revenueCosted - m.cost,
      reason: 'валовая прибыль = выручка с себестоимостью − себестоимость',
    );
    var sum = 0;
    var rows = 0;
    for (final s in overview.stores) {
      final v = s.margin;
      if (v == null) continue;
      rows++;
      sum += v.grossProfit;
      final row = key('margin-${s.info.code}');
      await show(row, name: 'валовая прибыль ${s.info.code}');
      final texts = textsIn(row);
      expect(texts, contains(s.info.name), reason: 'название ${s.info.code}');
      expect(
        texts,
        contains(_r(v.grossProfit)),
        reason: 'валовая прибыль ${s.info.code}: $texts',
      );
      expect(
        texts,
        contains(marginLine(v)),
        reason: 'маржа и наценка ${s.info.code}: $texts',
      );
    }
    expect(
      rows,
      greaterThan(0),
      reason: 'хотя бы у одного магазина есть маржа',
    );
    if (rows == overview.stores.length) {
      expect(
        sum,
        m.grossProfit,
        reason: 'прибыль итога равна сумме магазинов до копейки',
      );
    }
    await show(key('margin-total'), name: 'итог валовой прибыли');
    final total = textsIn(key('margin-total'));
    expect(total, contains(_r(m.grossProfit)), reason: 'итог: $total');
    expect(total, contains(marginLine(m)), reason: 'итог: $total');
    expect(
      find.textContaining('Себестоимость есть за'),
      findsWidgets,
      reason: 'подпись периода покрытия себестоимости',
    );
  }

  /// Блок «Валовая прибыль» в карточке магазина: выручка с себестоимостью, себестоимость, прибыль, проценты, продажи без себестоимости (если есть)
  /// и строки по месяцам равны ответу API.
  Future<void> expectMarginCard(StoreCard c) async {
    final v = c.margin;
    expect(
      v,
      isNotNull,
      reason: 'у демо после seeddemo --enrich у магазина есть валовая прибыль',
    );
    await show(key('margin-profit'), name: 'валовая прибыль магазина');
    expect(
      textsIn(key('margin-revenue')),
      contains(_r(v!.revenueCosted)),
      reason: 'выручка с себестоимостью',
    );
    expect(textsIn(key('margin-cost')), contains(_r(v.cost)));
    final profit = textsIn(key('margin-profit'));
    expect(profit, contains(_r(v.grossProfit)), reason: '$profit');
    expect(profit, contains(marginLine(v)), reason: '$profit');
    expect(v.grossProfit, v.revenueCosted - v.cost);
    if (v.noCostRevenue > 0) {
      expect(
        textsIn(key('margin-no-cost')),
        contains(_r(v.noCostRevenue)),
        reason: 'продажи без себестоимости',
      );
    } else {
      expect(key('margin-no-cost'), findsNothing);
    }
    for (final m in c.marginMonths) {
      final row = key('margin-month-${m.month}');
      await show(row, name: 'месяц ${m.month}');
      expect(
        textsIn(row),
        contains(_r(m.view.grossProfit)),
        reason: 'валовая прибыль за ${m.month}',
      );
    }
  }

  /// Плашка на «Магазинах»: снять последний магазин, «Готово»: остаются остальные, итог равен ответу сервера по этому набору; вернуть
  /// «Все магазины»: строки и итог по компании прежние (итог «Все магазины» не меняется).
  Future<void> walkStoresFilter(DemoFacts f) async {
    await top();
    final all = f.dimensions.stores;
    final last = all.last;
    final labelAll = textOf('store-filter-label');
    expect(labelAll, 'Все магазины');
    await tap(key('store-filter'));
    await tap(
      key('store-row-${last.id}'),
      name: 'строка ${last.code} в плашке',
    );
    await tap(key('store-done'));
    await top();
    expect(textOf('store-filter-label'), isNot(labelAll));
    await top();
    await show(find.text('Итог по магазину'), name: 'итог набора');
    expectTotals(
      'Итог по магазину',
      revenue: f.part.totalRevenue,
      expenses: f.part.totalExpenses,
      profit: f.part.totalProfit,
    );
    for (final s in f.part.stores) {
      expect(key('store-${s.info.code}'), findsOneWidget);
    }
    expect(
      key('store-${last.code}'),
      findsNothing,
      reason: 'снятого магазина ${last.code} в списке нет',
    );
    expect(
      f.part.totalRevenue,
      lessThan(f.overview.totalRevenue),
      reason: 'выручка набора меньше выручки «Всех магазинов»',
    );
    await top();
    await tap(key('store-filter'));
    await tap(key('store-row-all'));
    await tap(key('store-done'));
    await top();
    expect(textOf('store-filter-label'), labelAll);
    await top();
    await show(find.text('Итог по компании'), name: 'итог по компании');
    expectTotals(
      'Итог по компании',
      revenue: f.overview.totalRevenue,
      expenses: f.overview.totalExpenses,
      profit: f.overview.totalProfit,
      shared: f.overview.shared,
    );
    for (final s in f.overview.stores) {
      expect(key('store-${s.info.code}'), findsOneWidget);
    }
  }

  /// Карточка первого магазина: адрес, площадь, выручка, расходы, прибыль, сотрудники, расходы по статьям, сравнение с другими.
  Future<void> walkStoreCard(DemoFacts f) async {
    final c = f.store;
    final s = c.store!;
    await top();
    await tap(key('store-${s.code}'), name: 'строка магазина ${s.code}');
    await show(key('store-per-m2'), name: 'сравнение: выручка на м²');
    expect(find.text(s.name), findsWidgets, reason: 'название магазина');
    expect(find.text(s.address), findsOneWidget, reason: 'адрес');
    expect(find.textContaining('${s.areaM2} м²'), findsOneWidget);
    await top();
    final card = cardTitled(c.label);
    final texts = textsIn(card);
    for (final v in [c.revenue, c.expenses, c.profit]) {
      expect(texts, contains(_r(v)), reason: 'карточка ${s.code}: $texts');
    }
    expect(texts, contains('${c.employees}'), reason: 'сотрудников');
    for (final cat in c.categories) {
      await show(find.text(cat.category), name: 'статья ${cat.category}');
      final row = find.ancestor(
        of: find.text(cat.category),
        matching: find.byType(DetailCard),
      );
      final t = textsIn(row);
      expect(t, contains(_r(cat.amount)), reason: '«${cat.category}»: $t');
      final share = (cat.shareBps / 100)
          .toStringAsFixed(1)
          .replaceAll('.', ',');
      expect(t, contains('$share% расходов магазина'));
    }
    final perM2 = textsIn(key('store-per-m2'));
    expect(perM2, contains(_r(c.perM2)), reason: 'выручка на м²: $perM2');
    if (c.storesInAverage > 0) {
      expect(perM2, contains('В среднем по магазинам ${_r(c.avgPerM2)}'));
    }
    final perEmp = textsIn(key('store-per-employee'));
    if (c.employees > 0) {
      expect(perEmp, contains(_r(c.perEmployee)), reason: '$perEmp');
    } else {
      expect(perEmp, contains('Нет данных'));
    }
    await expectMarginCard(c);
    expect(tester.takeException(), isNull);
    await back();
    await show(key('stores-bars'), name: 'вернулись в «Магазины»');
    await back();
    expect(key('open-stores'), findsOneWidget, reason: 'вернулись на «Ещё»');
  }

  /// Ввод в поиск: на симуляторе голый `tester.enterText` текст не вводил, поэтому нажатие, клавиатура и `testTextInput` (охрана no_secret_output_test).
  Future<void> typeSearch(String query) async {
    final field = key('employees-search');
    await show(field);
    await tester.tap(field);
    await settle();
    await tester.showKeyboard(field);
    tester.testTextInput.enterText(query);
    await settle();
    expect(tester.widget<TextField>(field).controller!.text, query);
  }

  /// «Ещё» → «Сотрудники»: число и ФОТ, отделы со счётом и ФОТ, строки сотрудников, поиск, фильтр по отделу.
  Future<void> walkEmployees(DemoFacts f) async {
    final e = f.employees;
    await tap(key('open-employees'), name: 'строка «Сотрудники» в «Ещё»');
    await show(key('employees-payroll'), name: 'ФОТ и число сотрудников');
    await top();
    expect(key('employees-owner-only'), findsOneWidget);
    await show(key('employees-payroll'));
    final head = textsIn(key('employees-payroll'));
    expect(head, contains('Сотрудников: ${e.employees.length}'));
    expect(head, contains(_r(e.payroll)), reason: 'ФОТ: $head');
    expect(
      e.departments.fold<int>(0, (s, g) => s + g.count),
      e.employees.length,
      reason: 'сумма отделов равна числу сотрудников',
    );
    expect(
      e.departments.fold<int>(0, (s, g) => s + g.payroll),
      e.payroll,
      reason: 'сумма ФОТ отделов равна ФОТ компании до копейки',
    );
    for (final g in e.departments) {
      await show(
        find.text('${g.name}: ${g.count} чел.'),
        name: 'отдел ${g.name}',
      );
      final t = textsIn(cardTitled('${g.name}: ${g.count} чел.'));
      expect(t, contains('ФОТ отдела'));
      expect(t, contains(_r(g.payroll)), reason: 'ФОТ отдела ${g.name}: $t');
    }
    for (final emp in [e.employees.first, e.employees.last]) {
      final row = key('employee-${emp.id}');
      await show(row, name: 'сотрудник ${emp.id}');
      final t = textsIn(row);
      expect(t, contains(emp.name));
      expect(t, contains(emp.position));
      expect(t, contains(_r(emp.payroll)), reason: 'ФОТ сотрудника: $t');
    }

    // поиск по фамилии первого сотрудника: он найден, все показанные подходят под запрос
    await top();
    final query = e.employees.first.name.split(' ').first;
    await typeSearch(query);
    final shown = keysWith('employee-');
    expect(
      shown,
      contains('employee-${e.employees.first.id}'),
      reason: 'поиск «$query» находит сотрудника',
    );
    for (final emp in e.employees) {
      if (!shown.contains('employee-${emp.id}')) continue;
      final hay = '${emp.name} ${emp.position}'.toLowerCase();
      expect(hay, contains(query.toLowerCase()), reason: 'в выдаче «$query»');
    }
    notes.add(
      'поиск сотрудников набран через typeSearch (${query.length} знаков): в выдаче ${shown.length} из ${e.employees.length}, поле очищено и список полный',
    );
    await typeSearch('');
    expect(
      key('employee-${e.employees.first.id}'),
      findsOneWidget,
      reason: 'поиск очищен, список полный',
    );

    // фильтр по отделу: остаётся один отдел с прежним числом людей
    final g = e.departments.first;
    await top();
    await tap(key('employees-dept-${g.departmentId}'));
    await show(find.text('${g.name}: ${g.count} чел.'));
    for (final other in e.departments.skip(1)) {
      expect(
        find.text('${other.name}: ${other.count} чел.'),
        findsNothing,
        reason: 'отдел ${other.name} скрыт фильтром',
      );
    }
    await top();
    await tap(key('employees-dept-all'));
    for (final other in e.departments) {
      await show(find.text('${other.name}: ${other.count} чел.'));
    }
    expect(tester.takeException(), isNull);
    await back();
    expect(key('open-employees'), findsOneWidget, reason: 'вернулись на «Ещё»');
  }

  /// «Ещё» → «Налоги»: ближайший платёж, УСН по периодам, оценка за год; период открывается, «К уплате» равна строке списка. Если [storeSelected]
  /// истинно, перед шагом на «Магазинах» выбран не весь набор: налоги по компании и от плашки не зависят.
  Future<void> walkTax(DemoFacts f, {bool storeSelected = false}) =>
      walkTaxOf(f.tax, storeSelected: storeSelected);

  /// «Налоги» по ответу [t]: те же шаги для любого режима. У «доходов» ([TaxOverview.incomeOnly]) дополнительно: подпись блока без
  /// «минус принимаемые расходы» и без минимального налога, у периода нет шагов про расходы и минимальный налог, а налог равен ставке
  /// от доходов нарастающим итогом (округление половины вверх до копейки), без минимального налога. Налог не зависит от расходов.
  Future<void> walkTaxOf(TaxOverview t, {bool storeSelected = false}) async {
    final where = storeSelected ? ' (выбран не весь набор магазинов)' : '';
    await tap(key('open-tax'), name: 'строка «Налоги» в «Ещё»$where');
    await show(key('tax-open-calendar'), name: 'кнопка календаря');
    final next = t.nextPayment;
    if (next != null) {
      final texts = textsIn(cardTitled('Ближайший платёж'));
      expect(texts, contains(next.title), reason: 'ближайший платёж$where');
      if (next.amount != null) {
        expect(texts, contains(_r(next.amount!)), reason: '$texts$where');
      }
    }
    await show(find.text('УСН за ${t.year} год'), name: 'блок УСН');
    if (t.incomeOnly) {
      await show(
        find.text(
          'Нарастающим итогом с 1 января. Ставка ${formatRate(t.rateBps)} от доходов.',
        ),
        name: 'подпись блока УСН «доходы»',
      );
      expect(
        find.text(
          'Нарастающим итогом с 1 января. Ставка ${formatRate(t.rateBps)} от доходов минус принимаемые расходы, минимальный налог ${formatRate(t.minTaxBps)} от доходов.',
        ),
        findsNothing,
        reason:
            'у «доходов» в подписи блока нет расходов и минимального налога$where',
      );
      for (final q in t.quarters.where(
        (q) => q.status != TaxPeriodStatus.future,
      )) {
        expect(q.minTax, 0, reason: 'минимальный налог у «доходов»: ${q.key}');
        expect(
          q.minApplies,
          isFalse,
          reason: 'минимальный налог применён: ${q.key}',
        );
        expect(
          q.tax,
          (q.income * t.rateBps + 5000) ~/ 10000,
          reason: 'налог ${q.key} равен ставке от доходов нарастающим итогом',
        );
        expect(q.toPay, q.tax, reason: 'к уплате ${q.key} равно налогу');
      }
    } else {
      await show(
        find.text(
          'Нарастающим итогом с 1 января. Ставка ${formatRate(t.rateBps)} от доходов минус принимаемые расходы, минимальный налог ${formatRate(t.minTaxBps)} от доходов.',
        ),
        name: 'подпись блока УСН «доходы минус расходы»',
      );
    }
    for (final q in t.quarters) {
      final row = key('tax-period-${q.key}');
      await show(row, name: 'период ${q.key}');
      final texts = textsIn(row);
      expect(texts, contains(q.label), reason: 'период ${q.key}$where');
      expect(
        texts,
        contains(q.status == TaxPeriodStatus.future ? '—' : _r(q.toPay)),
        reason: 'к уплате за ${q.key}: $texts$where',
      );
    }
    await show(find.text('Оценка за год'), name: 'оценка за год');
    expect(
      textsIn(cardTitled('Оценка за год')),
      contains(_r(t.yearEstimate)),
      reason: 'налог за год$where',
    );
    expect(
      find.textContaining('Ставка ${formatRate(t.rateBps)}'),
      findsWidgets,
      reason: 'ставка УСН в подписи блока$where',
    );
    // «Расчёт УСН» первого периода с суммой: «К уплате» равна строке списка
    final open = t.quarters.firstWhere(
      (q) => q.status != TaxPeriodStatus.future,
    );
    await tap(key('tax-period-${open.key}'), name: 'период ${open.key}');
    await show(key('tax-usn-topay'), name: 'К уплате за период');
    expect(
      textsIn(key('tax-usn-topay')),
      contains(_r(open.toPay)),
      reason: 'расчёт УСН за ${open.key} равен строке списка$where',
    );
    if (t.incomeOnly) {
      await show(
        find.text('2. Налог ${formatRate(t.rateBps)} от доходов'),
        name: 'шаг «Налог» у «доходов»',
      );
      expect(
        find.textContaining('Минимальный налог'),
        findsNothing,
        reason: 'у «доходов» в расчёте нет минимального налога$where',
      );
      expect(
        find.text('2. Расходы по учёту'),
        findsNothing,
        reason: 'у «доходов» расходы налог не уменьшают$where',
      );
    } else {
      await show(
        find.text('2. Расходы по учёту'),
        name: 'шаг «Расходы по учёту»',
      );
    }
    expect(tester.takeException(), isNull);
    await back();
    await show(key('tax-open-calendar'));
    await back();
    expect(key('open-tax'), findsOneWidget, reason: 'вернулись на «Ещё»');
  }

  /// Налоги при выбранном наборе магазинов не меняются: выбор снимает последний магазин на «Магазинах», налоги остаются прежними, потом
  /// «Все магазины» возвращены. Идёт после [walkTax] без выбора.
  Future<void> walkTaxIgnoresStoreSelection(DemoFacts f) async {
    await tap(key('open-stores'), name: 'строка «Магазины» в «Ещё»');
    await show(key('store-plate'), name: 'плашка магазинов');
    final last = f.dimensions.stores.last;
    await tap(key('store-filter'));
    await tap(key('store-row-${last.id}'));
    await tap(key('store-done'));
    await top();
    expect(textOf('store-filter-label'), isNot('Все магазины'));
    await back();
    await walkTax(f, storeSelected: true);
    await tap(key('open-stores'));
    await show(key('store-plate'));
    await tap(key('store-filter'));
    await tap(key('store-row-all'));
    await tap(key('store-done'));
    await top();
    expect(textOf('store-filter-label'), 'Все магазины');
    await back();
    expect(key('open-stores'), findsOneWidget, reason: 'вернулись на «Ещё»');
  }
}
