import 'package:app/app/shell.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/format/money.dart';
import 'package:app/features/charts/ui/chart_details.dart';
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:app/features/charts/ui/charts_messages.dart'
    show chartsAsOfText;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/support/chart_checks.dart';
import '../app/shell_test.dart' show maxIosScale, openTab, pumpShell;
import '../support/charts_fixture.dart';
import '../support/roboto.dart';

// DetailReader и проверка деталей слоя 5 (integration_test/support/chart_checks.dart) на настоящем приложении с образцами: чтение
// деталей должно работать на любом масштабе и при любом положении прокрутки, а проверка — ловить неправильные детали.

DetailReader readerFor(WidgetTester tester) => DetailReader(
  tester,
  tester.pumpAndSettle,
  (d) => tester.pump(d),
  ChartReader(tester, tester.pumpAndSettle),
);

Future<DetailReader> openCharts(
  WidgetTester tester, {
  double scale = 1.0,
  Size size = const Size(402, 874),
}) async {
  await pumpShell(
    tester,
    charts: ChartsFixture(),
    size: size,
    textScale: scale,
  );
  await openTab(tester, 'Графики');
  return readerFor(tester);
}

void main() {
  setUpAll(loadRoboto);

  const titles = {
    'balance': 'Деньги на счёте',
    'expenses': 'Расходы по статьям',
    'receivables': 'Кто должен',
    'payments': 'Платежи на 30 дней',
  };

  test('список деталей совпадает с путями роутера', () {
    expect(chartDetailIds, titles.keys.toList());
  });

  for (final scale in [1.0, 2.0, maxIosScale]) {
    testWidgets(
      'открыть каждую деталь, прочитать заголовок и вернуться (масштаб $scale)',
      (tester) async {
        final d = await openCharts(tester, scale: scale);
        for (final id in chartDetailIds) {
          await d.open(id);
          expect(await d.titleText(), titles[id]);
          expect(find.byType(AppNavBar), findsNothing);
          await d.back();
        }
      },
    );

    for (final id in chartDetailIds) {
      testWidgets(
        'проверка деталей слоя 5 проходит на «$id» (масштаб $scale)',
        (tester) async {
          final handle = tester.ensureSemantics();
          final d = await openCharts(tester, scale: scale);
          await d.open(id);
          expect(await d.check(title: titles[id]!), isEmpty);
          handle.dispose();
        },
      );
    }
  }

  testWidgets(
    'строка таблицы читается и тогда, когда её карточка ниже построенной области (список наверху)',
    (tester) async {
      final d = await openCharts(
        tester,
        scale: maxIosScale,
        size: const Size(320, 300),
      );
      await d.open('expenses');
      await d.top();
      final firstWeek = find.byKey(const Key('detail-row-5'));
      expect(
        firstWeek,
        findsNothing,
        reason: 'предусловие: строка не построена',
      );
      // читается: строка показывается сама, текст берётся из образца платежей
      final item = sampleExpenses().items.last;
      await d.expectRow(item.other ? 5 : 0, [
        formatKopecks(item.amountKopecks),
      ], reason: 'последняя статья');
      expect(find.byKey(const Key('detail-row-5')), findsOneWidget);
    },
  );

  for (final (scale, hasChart) in [
    (1.0, true),
    (2.0, true),
    (maxIosScale, false),
  ]) {
    testWidgets(
      'график остатка и столбцы платежей: есть = $hasChart по всему списку (масштаб $scale)',
      (tester) async {
        final d = await openCharts(tester, scale: scale);
        await d.open('balance');
        expect(await d.hasLine(), hasChart, reason: 'остаток');
        await d.back();
        await d.open('payments');
        expect(await d.hasBars(), hasChart, reason: 'платежи');
      },
    );
  }

  testWidgets(
    'ряд линии и группы столбцов читаются после показа карточки графика',
    (tester) async {
      final d = await openCharts(tester);
      await d.open('balance');
      expect(await d.lineValues(), [
        for (final p in sampleBalance().points) p.valueKopecks,
      ]);
      await d.back();
      await d.open('payments');
      await d.bottom();
      expect((await d.barGroups()).length, samplePayments().weeks.length);
    },
  );

  testWidgets('выбор месяца расходов: прошлый грузится, выбранный отмечен', (
    tester,
  ) async {
    final d = await openCharts(tester);
    await d.open('expenses');
    expect(await d.monthChosen(last: false), isTrue);
    await d.chooseMonth(last: true);
    expect(await d.monthChosen(last: true), isTrue);
    expect(await d.monthChosen(last: false), isFalse);
    await d.expectRow(0, ['Зарплата'], reason: 'строка прошлого месяца');
    await d.chooseMonth(last: false);
    expect(await d.monthChosen(last: false), isTrue);
  });

  testWidgets(
    'пометка «Шкала не с нуля» в детали: ждём «есть» — есть; ждём «нет» — падение',
    (tester) async {
      final d = await openCharts(tester);
      await d.open('balance');
      await d.expectAxisNote(present: true);
      Object? error;
      try {
        await d.expectAxisNote(present: false);
      } on TestFailure catch (e) {
        error = e;
      }
      expect(
        error,
        isNotNull,
        reason: 'ожидание «пометки нет» при усечённой оси должно упасть',
      );
    },
  );

  testWidgets(
    'пометка при крупном шрифте: графика нет, «нет» подтверждается без падения',
    (tester) async {
      final d = await openCharts(tester, scale: maxIosScale);
      await d.open('balance');
      await d.expectAxisNote(present: false);
    },
  );

  group('два обхода подряд: верх списка после обхода деталей', () {
    // как слой 1: обход на 1.0, затем на 2.0 в том же входе; после первого обхода (детали и возврат) список остаётся прокрученным
    Future<void> tour(WidgetTester tester, {required double scale}) async {
      final cards = ChartReader(tester, tester.pumpAndSettle);
      final d = DetailReader(
        tester,
        tester.pumpAndSettle,
        (dur) => tester.pump(dur),
        cards,
      );
      await waitChartsLoadedWith(
        tester,
        (dur) => tester.pump(dur),
        tester.pumpAndSettle,
      );
      await cards.top();
      await cards.expectTitle();
      expect(await cards.asOfText(), chartsAsOfText(chartsAsOf));
      await cards.expectPeriodButtons(selected: 6);
      for (final id in chartDetailIds) {
        await d.open(id);
        expect(await d.titleText(), isNotEmpty);
        await d.back();
      }
      // детали открывались и закрывались: список теперь не наверху
      expect(
        find.byKey(const Key('charts-title')),
        findsNothing,
        reason: 'предусловие: после обхода верх ленивого списка не построен',
      );
    }

    testWidgets('1.0 затем 2.0: второй обход проходит', (tester) async {
      await pumpShell(
        tester,
        charts: ChartsFixture(),
        size: const Size(402, 600),
      );
      await openTab(tester, 'Графики');
      await tour(tester, scale: 1.0);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      await tester.pumpAndSettle();
      await tour(tester, scale: 2.0);
    });

    testWidgets(
      'верх читается и после прокрутки вниз: переключатель периода и «Данные на …»',
      (tester) async {
        await pumpShell(
          tester,
          charts: ChartsFixture(),
          size: const Size(402, 600),
        );
        await openTab(tester, 'Графики');
        final cards = ChartReader(tester, tester.pumpAndSettle);
        await cards.show('payments');
        expect(
          find.byKey(const Key('period-12')),
          findsNothing,
          reason: 'предусловие',
        );
        await cards.tapPeriod(12);
        await waitChartsLoadedWith(
          tester,
          (d) => tester.pump(d),
          tester.pumpAndSettle,
        );
        await cards.expectPeriodButtons(selected: 12);
        await cards.show('payments');
        expect(await cards.asOfText(), chartsAsOfText(chartsAsOf));
      },
    );
  });

  testWidgets('нет такой строки: падение называет её', (tester) async {
    final d = await openCharts(tester);
    await d.open('payments');
    Object? error;
    try {
      await d.expectRow(99, ['x'], reason: 'нет');
    } on TestFailure catch (e) {
      error = e;
    }
    expect(error.toString(), contains('row-99'));
  });

  group('проверка ловит неправильные детали', () {
    Future<List<String>> checkFake(
      WidgetTester tester,
      List<Widget> children,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: ChartDetailPage(
            title: 'Заголовок',
            onRefresh: () async {},
            children: children,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return readerFor(tester).check(title: 'Заголовок');
    }

    testWidgets('две подписи для чтения вслух — замечание', (tester) async {
      final handle = tester.ensureSemantics();
      final problems = await checkFake(tester, [
        const ChartSemantics(speech: 'Раз', child: Text('а')),
        const ChartSemantics(speech: 'Два', child: Text('б')),
      ]);
      expect(problems.single, contains('нужна одна'));
      handle.dispose();
    });

    testWidgets('нет подписи — замечание', (tester) async {
      final handle = tester.ensureSemantics();
      final problems = await checkFake(tester, [const Text('просто текст')]);
      expect(problems.single, contains('ChartSemantics) 0'));
      handle.dispose();
    });

    testWidgets('светлый текст и пустая подпись — замечания', (tester) async {
      final handle = tester.ensureSemantics();
      final problems = await checkFake(tester, [
        const ChartSemantics(speech: '  ', child: Text('а')),
        const Text('бледный', style: TextStyle(color: Color(0xFFCCCCCC))),
      ]);
      expect(
        problems.any((p) => p.contains('пуста')),
        isTrue,
        reason: '$problems',
      );
      expect(
        problems.any((p) => p.contains('нужно не меньше 4.5:1')),
        isTrue,
        reason: '$problems',
      );
      handle.dispose();
    });

    testWidgets('график с собственным узлом семантики — замечание', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final problems = await checkFake(tester, [
        const ChartSemantics(speech: 'Раз', child: Text('а')),
        Semantics(
          label: 'мой узел',
          child: const SegmentedBar(
            segments: [BarSegment(1, Color(0xFF0F5E6E))],
          ),
        ),
      ]);
      expect(
        problems.any((p) => p.contains('собственный узел')),
        isTrue,
        reason: '$problems',
      );
      handle.dispose();
    });
  });
}
