import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/app/shell.dart';
import 'package:app/features/control/data/control_models.dart';
import 'package:app/features/debts/data/debts_models.dart';
import 'package:app/features/expenses/data/expenses_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../support/control_fixture.dart';
import '../support/debts_fixture.dart' as debts_fx;
import '../support/expenses_fixture.dart';
import '../support/roboto.dart';
import '../app/shell_test.dart' show pumpShell;

// Замер открытия тяжёлых экранов (без телефона): число построенных элементов и время кадров виджет-теста на объёмах данных пилота
// и на увеличенных. Тест VM, не устройство и не raster: значения только ОТНОСИТЕЛЬНЫЕ (debug даёт кратно больше, чем profile/release),
// сравнивать можно экран с экраном и «до» с «после». По умолчанию пропущен; запуск:
//   flutter test test/perf/open_screen_measure_test.dart --dart-define=PERF_MEASURE=true
// Выводит строки `MEASURE …` (экран, элементов, кадров, максимальный кадр мс, сумма мс, кадр с данными).

const bool _measure = bool.fromEnvironment('PERF_MEASURE');

String _date(int i) => '2026-09-${(i % 28 + 1).toString().padLeft(2, '0')}';

void main() {
  setUpAll(loadRoboto);

  Future<void> run(
    WidgetTester t,
    String name,
    String tab,
    String path, {
    ExpensesFixture? expenses,
    ControlFixture? control,
    debts_fx.DebtsFixture? debts,
  }) async {
    final before = moneyLoaderAnimationsEnabled;
    moneyLoaderAnimationsEnabled = true;
    addTearDown(() => moneyLoaderAnimationsEnabled = before);
    await pumpShell(
      t,
      expenses: expenses ?? ExpensesFixture(),
      control: control ?? ControlFixture(),
      debts: debts ?? debts_fx.DebtsFixture(),
    );
    final router = GoRouter.of(t.element(find.byType(AppShell)));
    router.go(tab);
    await t.pumpAndSettle();
    for (final pass in ['холодный', 'тёплый']) {
      final before = t.allElements.length;
      router.push(path);
      final sw = Stopwatch();
      var max = 0.0;
      var slideMax = 0.0;
      final heavy = <String>[];
      var sum = 0.0;
      var frames = 0;
      for (var i = 0; i < 40; i++) {
        sw.reset();
        sw.start();
        await t.pump(const Duration(milliseconds: 16));
        sw.stop();
        final ms = sw.elapsedMicroseconds / 1000;
        frames++;
        sum += ms;
        if (ms > max) max = ms;
        if (i < 27 && ms > slideMax) slideMax = ms;
        if (ms > 15) heavy.add('$i:${ms.toStringAsFixed(0)}');
      }
      await t.pumpAndSettle();
      // ignore: avoid_print
      print(
        'MEASURE $name [$pass]: элементов ${t.allElements.length} (до $before), кадров $frames, макс ${max.toStringAsFixed(1)} мс (в сдвиге ${slideMax.toStringAsFixed(1)}), сумма ${sum.toStringAsFixed(0)} мс, кадры>15мс [${heavy.join(' ')}]',
      );
      router.pop();
      await t.pumpAndSettle();
    }
  }

  ExpensesFixture expensesWith({
    int review = 50,
    int categories = 25,
    int payments = 200,
  }) {
    final f = ExpensesFixture();
    when(() => f.api.review(offset: any(named: 'offset'))).thenAnswer(
      (_) async => ExpenseReview.fromJson({
        'as_of': '2026-09-15',
        'total_count': review,
        'total_kopecks': 5000000,
        'offset': 0,
        'items': [
          for (var i = 0; i < review; i++)
            {
              'key': 'u$i',
              'date': _date(i),
              'counterparty': 'Поставщик ${i % 40}',
              'doc_kind': 'Списание с расчетного счета',
              'amount_kopecks': 2500000 + i,
            },
        ],
        'categories': ['Аренда', 'Закупки', 'Реклама'],
      }),
    );
    when(() => f.api.overview(any(), period: any(named: 'period'))).thenAnswer((
      _,
    ) async {
      final json = overviewJson();
      json['categories'] = [
        for (var i = 0; i < categories; i++)
          categoryRowJson('Статья $i', i % 8, 1000000 + i, 100, review: i == 3),
      ];
      return ExpensesOverview.fromJson(json);
    });
    when(
      () => f.api.category(
        any(),
        range: any(named: 'range'),
        period: any(named: 'period'),
        by: any(named: 'by'),
      ),
    ).thenAnswer((_) async {
      final json = categoryJson(payments: true);
      json['payments'] = [
        for (var i = 0; i < payments; i++)
          {
            'key': 'k$i',
            'date': _date(i),
            'counterparty': 'Поставщик ${i % 40}',
            'doc_kind': 'Списание с расчетного счета',
            'amount_kopecks': 1500000 + i,
          },
      ];
      json['payment_count'] = payments;
      return ExpenseCategoryDetail.fromJson(json);
    });
    return f;
  }

  ControlFixture controlWith(int findings) {
    final f = ControlFixture();
    when(() => f.api.findings(includeResolved: any(named: 'includeResolved')))
        .thenAnswer((_) async {
          final json = listJson();
          json['findings'] = [
            for (var i = 0; i < findings; i++)
              findingJson(
                id: 'f$i',
                key: 'f$i|x|2026-09',
                importance: ['important', 'attention', 'info'][i % 3],
                title: 'Находка $i',
              ),
          ];
          return ControlList.fromJson(json);
        });
    return f;
  }

  debts_fx.DebtsFixture debtsWith(int rows) {
    final f = debts_fx.DebtsFixture();
    when(
      () => f.api.overview(
        any(),
        limit: any(named: 'limit'),
        offset: any(named: 'offset'),
      ),
    ).thenAnswer((_) async {
      return DebtsOverview.fromJson(
        debts_fx.overviewJson(
          items: [
            for (var i = 0; i < rows; i++)
              debts_fx.itemJson(
                'Покупатель $i',
                1000000 + i,
                overdue: i % 2 == 0,
                daysOverdue: i % 90,
                age: 10 + i,
              ),
          ],
          count: rows,
          matched: rows,
        ),
      );
    });
    return f;
  }

  final cases =
      <
        (
          String,
          String,
          String,
          ExpensesFixture? Function(),
          ControlFixture? Function(),
          debts_fx.DebtsFixture? Function(),
        )
      >[
        (
          'Ещё → Расходы (25 статей)',
          '/more',
          '/more/expenses',
          () => expensesWith(),
          () => null,
          () => null,
        ),
        (
          'Расходы → Требует проверки (50 строк, страница пилота)',
          '/more',
          '/more/expenses/review',
          () => expensesWith(),
          () => null,
          () => null,
        ),
        (
          'Расходы → Требует проверки (300 строк, после «Ещё»)',
          '/more',
          '/more/expenses/review',
          () => expensesWith(review: 300),
          () => null,
          () => null,
        ),
        (
          'Расходы → статья, платежи (200 строк, предел сервера)',
          '/more',
          '/more/expenses/category?name=Аренда',
          () => expensesWith(),
          () => null,
          () => null,
        ),
        (
          'Ещё → Долги (10 строк, страница пилота)',
          '/more',
          '/more/debts',
          () => null,
          () => null,
          () => debtsWith(10),
        ),
        (
          'Ещё → Долги (100 строк)',
          '/more',
          '/more/debts',
          () => null,
          () => null,
          () => debtsWith(100),
        ),
        (
          'Графики → Кто должен (10 строк)',
          '/charts',
          '/charts/receivables',
          () => null,
          () => null,
          () => debtsWith(10),
        ),
        (
          'Ещё → Контроль учёта (9 находок)',
          '/more',
          '/more/control',
          () => null,
          () => controlWith(9),
          () => null,
        ),
        (
          'Ещё → Контроль учёта (60 находок)',
          '/more',
          '/more/control',
          () => null,
          () => controlWith(60),
          () => null,
        ),
      ];
  for (final (name, tab, path, ex, ct, db) in cases) {
    testWidgets('замер: $name', (t) async {
      await run(t, name, tab, path, expenses: ex(), control: ct(), debts: db());
    }, skip: !_measure);
  }

  // Разбор JSON на главном изоляте: время одного `fromJson` на самых больших ответах сервера (страница «Требует проверки» 100 строк,
  // платежи статьи 200 строк, 100 долгов, 60 находок). Меньше кадра (16 мс) на порядки: `compute` не нужен.
  testWidgets('замер: разбор JSON самых больших ответов', (t) async {
    String time(String name, void Function() parse) {
      for (var i = 0; i < 50; i++) {
        parse();
      }
      final sw = Stopwatch()..start();
      const runs = 200;
      for (var i = 0; i < runs; i++) {
        parse();
      }
      return 'MEASURE разбор $name: ${(sw.elapsedMicroseconds / runs).toStringAsFixed(0)} мкс';
    }

    final review = reviewJson(count: 100);
    review['items'] = [
      for (var i = 0; i < 100; i++)
        {
          'key': 'u$i',
          'date': _date(i),
          'counterparty': 'П $i',
          'doc_kind': 'Д',
          'amount_kopecks': 1000 + i,
        },
    ];
    final category = categoryJson(payments: true);
    category['payments'] = [
      for (var i = 0; i < 200; i++)
        {
          'key': 'k$i',
          'date': _date(i),
          'counterparty': 'П $i',
          'doc_kind': 'Д',
          'amount_kopecks': 1000 + i,
        },
    ];
    final debts = debts_fx.overviewJson(
      items: [
        for (var i = 0; i < 100; i++) debts_fx.itemJson('П $i', 1000 + i),
      ],
      count: 100,
      matched: 100,
    );
    final control = listJson();
    control['findings'] = [
      for (var i = 0; i < 60; i++) findingJson(id: 'f$i', key: 'f$i|x|2026-09'),
    ];
    // ignore: avoid_print
    print(
      time(
        '«Требует проверки», 100 строк',
        () => ExpenseReview.fromJson(review),
      ),
    );
    // ignore: avoid_print
    print(
      time(
        'платежи статьи, 200 строк',
        () => ExpenseCategoryDetail.fromJson(category),
      ),
    );
    // ignore: avoid_print
    print(time('«Долги», 100 строк', () => DebtsOverview.fromJson(debts)));
    // ignore: avoid_print
    print(time('«Контроль», 60 находок', () => ControlList.fromJson(control)));
  }, skip: !_measure);
}
