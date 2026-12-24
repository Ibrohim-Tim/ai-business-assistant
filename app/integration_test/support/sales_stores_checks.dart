import 'dart:convert';

import 'package:app/core/format/money.dart' show formatWholeRubles;
import 'package:app/features/control/data/control_models.dart';
import 'package:app/features/stores/data/stores_models.dart';
import 'package:app/features/stores/ui/store_filter.dart'
    show dataUntilNote, salesNote;
import 'package:flutter_test/flutter_test.dart';

import 'stores_tax_checks.dart';

/// Ответы API третьего выдуманного демо-клиента (`seeddemo --sales-client`): розница из двух магазинов с продажами из баз, закрытый месяц в
/// журнале загрузки, намеренные расхождения продаж и учёта. На симуляторе их собирает запускатель до шага (команда хоста `facts sales_…`), в
/// виджет-тесте они берутся из подставного сервера. Шаги сверяют экраны с этими ответами, а не с «экран открылся».
class SalesFacts {
  SalesFacts({
    required this.overview,
    required this.store,
    required this.findings,
    required this.details,
    required this.quality,
  });

  /// «Магазины» за год без фильтра, режим продаж (`method = sales`).
  final StoresOverview overview;

  /// Карточка магазина, у которого продажи кончаются раньше конца данных (с «Данные до …»), за год.
  final StoreCard store;

  /// Все находки «Контроля» клиента; шаги проверяют те, у которых `id` начинается с `sales_`.
  final ControlList findings;

  /// Находки сверок продаж целиком (факты и вопрос), по порядку списка.
  final List<ControlFinding> details;

  /// «Качество данных».
  final ControlQuality quality;

  /// Находки сверок продаж в порядке списка.
  List<ControlFinding> get salesFindings => [
    for (final f in findings.findings)
      if (f.id.startsWith('sales_')) f,
  ];

  /// Проверки «Качества данных» по источникам продаж.
  List<QualityCheck> get salesChecks => [
    for (final c in quality.checks)
      if (c.id.startsWith('sales_')) c,
  ];

  static const maxFindings = 6;

  static Map<String, dynamic> _obj(String name, String answer) {
    final text = answer.startsWith('ok ') ? answer.substring(3) : answer;
    final decoded = jsonDecode(text);
    if (decoded is! Map<String, dynamic>) {
      throw FormatException('факты «$name»: ответ хоста не объект');
    }
    return decoded;
  }

  /// [call] — запрос к хосту: `facts <имя>` возвращает `ok <json>`. Находки целиком запрашиваются по номеру в списке сверок продаж.
  static Future<SalesFacts> load(Future<String> Function(String) call) async {
    final listJson = _obj('sales_findings', await call('facts sales_findings'));
    final list = ControlList.fromJson(listJson);
    final count = list.findings.where((f) => f.id.startsWith('sales_')).length;
    if (count > maxFindings) {
      throw FormatException(
        'находок сверок продаж $count, больше $maxFindings',
      );
    }
    final details = <ControlFinding>[];
    for (var i = 1; i <= count; i++) {
      details.add(
        ControlFinding.fromJson(
          _obj('sales_finding_$i', await call('facts sales_finding_$i')),
        ),
      );
    }
    return SalesFacts(
      overview: StoresOverview.fromJson(
        _obj('sales_overview', await call('facts sales_overview')),
      ),
      store: StoreCard.fromJson(
        _obj('sales_store', await call('facts sales_store')),
      ),
      findings: list,
      details: details,
      quality: ControlQuality.fromJson(
        _obj('sales_quality', await call('facts sales_quality')),
      ),
    );
  }
}

String _r(int kopecks) => formatWholeRubles(kopecks);

/// Шаги слоя симулятора для «Магазинов» и карточки магазина в режиме продаж баз, находок сверок продаж в «Контроле» и «Качества данных»
/// третьего демо-клиента. Только масштаб 1.0 (решение владельца: крупный шрифт для новых экранов не делается). Те же шаги идут без симулятора
/// в `test/integration_support/sales_stores_driver_test.dart` на подставном сервере.
class SalesStoresDriver extends StoresTaxDriver {
  SalesStoresDriver(super.tester, super.settle, {super.width});

  /// «Ещё» → «Магазины» в режиме продаж: у строк только выручка и «Данные до …» (расходов, прибыли, сотрудников нет), подпись способа расчёта,
  /// «Итог по магазинам» без склада и офиса, валовая прибыль равна ответу. Хотя бы у одного магазина продажи кончаются раньше (в демо так задумано).
  Future<void> walkSalesStores(SalesFacts f) async {
    expect(
      f.overview.salesBased,
      isTrue,
      reason: 'эталон: клиент в режиме продаж (method = sales)',
    );
    await tap(key('open-stores'), name: 'строка «Магазины» в «Ещё»');
    await show(key('stores-bars'), name: 'столбики выручки по месяцам');
    expect(tester.takeException(), isNull);
    final rows = f.overview.stores;
    expect(rows.length, greaterThanOrEqualTo(2), reason: 'в демо два магазина');
    expect(
      rows.fold<int>(0, (s, r) => s + r.revenue),
      f.overview.totalRevenue,
      reason: 'сумма выручки магазинов равна итогу до копейки',
    );
    expect(
      rows.any((s) => s.dataUntil != null),
      isTrue,
      reason: 'у одного магазина продажи кончаются раньше: «Данные до …»',
    );
    expect(
      find.text(salesNote),
      findsOneWidget,
      reason: 'подпись способа расчёта',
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
      expect(
        texts.where(
          (t) =>
              t.startsWith('Расходы') ||
              t.startsWith('Прибыль') ||
              t.contains('сотрудников'),
        ),
        isEmpty,
        reason: 'у режима продаж расходов, прибыли и сотрудников нет: $texts',
      );
      if (s.dataUntil != null) {
        expect(
          texts,
          contains(dataUntilNote(s.dataUntil!)),
          reason: 'данные до: $texts',
        );
      } else {
        expect(
          texts.where((t) => t.startsWith('Данные до')),
          isEmpty,
          reason: '${s.info.code}: $texts',
        );
      }
    }
    await show(find.text('Итог по магазинам'), name: 'итог по магазинам');
    expect(find.text('Итог по компании'), findsNothing);
    final total = textsIn(cardTitled('Итог по магазинам'));
    expect(total, contains('Выручка'));
    expect(
      total,
      contains(_r(f.overview.totalRevenue)),
      reason: 'итог: $total',
    );
    expect(total, isNot(contains('Склад и офис')));
    expect(
      total.where((t) => t.startsWith('Расходы') || t.startsWith('Прибыль')),
      isEmpty,
      reason: '$total',
    );
    await expectMarginOverviewOf(f.overview);
    expect(tester.takeException(), isNull);
  }

  /// Карточка магазина с «Данные до …»: выручка, подпись, валовая прибыль и нет расходов, прибыли, сотрудников.
  Future<void> walkSalesStoreCard(SalesFacts f) async {
    final c = f.store;
    final s = c.store!;
    expect(c.salesBased, isTrue, reason: 'эталон карточки: режим продаж');
    expect(c.dataUntil, isNotNull, reason: 'эталон карточки: «Данные до …»');
    await top();
    await tap(key('store-${s.code}'), name: 'строка магазина ${s.code}');
    await show(key('sales-note'), name: 'подпись способа расчёта');
    await top();
    final card = cardTitled(c.label);
    final texts = textsIn(card);
    expect(texts, contains(_r(c.revenue)), reason: 'выручка: $texts');
    expect(
      texts,
      contains(dataUntilNote(c.dataUntil!)),
      reason: 'данные до: $texts',
    );
    expect(texts, contains('Выручка'));
    expect(texts, isNot(contains('Расходы')));
    expect(texts, isNot(contains('Прибыль')));
    expect(texts, isNot(contains('Сотрудников')));
    expect(
      find.text(salesNote),
      findsWidgets,
      reason: 'подпись способа расчёта на карточке',
    );
    await expectMarginCard(c);
    expect(tester.takeException(), isNull);
    await back();
    await show(key('stores-bars'), name: 'вернулись в «Магазины»');
    await back();
    expect(key('open-stores'), findsOneWidget, reason: 'вернулись на «Ещё»');
  }

  /// «Ещё» → «Контроль учёта»: каждая находка сверок продаж есть в списке с заголовком и главным числом; первая открывается, заголовок, факты и
  /// вопрос равны ответу. «Качество данных»: строки проверок продаж с подписью и пояснением.
  Future<void> walkSalesControl(SalesFacts f) async {
    final sales = f.salesFindings;
    expect(
      sales,
      isNotEmpty,
      reason: 'эталон: у демо есть находки сверок продаж',
    );
    expect(f.details.length, sales.length, reason: 'находки целиком по списку');
    expect(
      f.salesChecks,
      isNotEmpty,
      reason: 'эталон: у демо есть проверки продаж',
    );
    await top();
    await tap(key('open-control'), name: 'строка «Контроль учёта» в «Ещё»');
    for (final x in sales) {
      final row = key('finding-${x.key}');
      await show(row, name: 'находка ${x.id}');
      final texts = textsIn(row);
      expect(texts, contains(x.title), reason: 'заголовок ${x.id}: $texts');
      expect(
        texts,
        contains(x.headline),
        reason: 'главное число ${x.id}: $texts',
      );
    }
    final first = sales.first;
    final full = f.details.first;
    expect(full.key, first.key, reason: 'находка целиком та же, что в списке');
    await tap(key('finding-${first.key}'), name: 'находка ${first.id}');
    await show(key('finding-headline'), name: 'заголовок находки');
    expect(textOf('finding-headline'), first.headline);
    await show(key('finding-facts'), name: 'факты находки');
    final facts = textsIn(key('finding-facts'));
    for (final fact in full.facts) {
      expect(facts, contains(fact.label), reason: 'подпись факта: $facts');
      expect(
        facts,
        contains(fact.value),
        reason: 'значение факта «${fact.label}»: $facts',
      );
    }
    await show(key('finding-question'), name: 'вопрос бухгалтеру');
    expect(
      find.descendant(
        of: key('finding-question'),
        matching: find.text(full.question),
      ),
      findsOneWidget,
      reason: 'вопрос бухгалтеру',
    );
    await back();
    await show(key('control-quality'), name: 'строка «Качество данных»');
    await tap(key('control-quality'), name: 'строка «Качество данных»');
    await show(key('quality-checks'), name: 'проверки данных');
    final checks = textsIn(key('quality-checks'));
    for (final c in f.salesChecks) {
      expect(checks, contains(c.label), reason: 'проверка «${c.id}»: $checks');
      expect(
        checks,
        contains(c.detail),
        reason: 'пояснение «${c.id}»: $checks',
      );
    }
    expect(tester.takeException(), isNull);
    await back();
    await back();
    expect(key('open-control'), findsOneWidget, reason: 'вернулись на «Ещё»');
  }
}
