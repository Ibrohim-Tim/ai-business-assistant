import 'package:app/app/shell.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/format/money.dart';
import 'package:app/features/charts/ui/chart_details.dart';
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:app/features/charts/ui/charts_messages.dart'
    show chartSelectHint, chartsAsOfText;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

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
    'profit': 'Прибыль',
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

  testWidgets(
    'выбор точки в деталях остатка, платежей и прибыли: нажатие, повтор, движение, семантика',
    (tester) async {
      final handle = tester.ensureSemantics();
      final d = await openCharts(tester);
      for (final (id, title) in [
        ('balance', 'Деньги на счёте'),
        ('payments', 'Платежи на 30 дней'),
        ('profit', 'Прибыль'),
      ]) {
        await d.open(id);
        expect(await d.infoText(), chartSelectHint, reason: id);
        await d.tapPoint(0);
        final first = await d.infoText();
        expect(first, isNot(chartSelectHint), reason: id);
        await d.tapPoint(4);
        expect(
          await d.infoText(),
          isNot(anyOf(first, chartSelectHint)),
          reason: id,
        );
        await d.dragAcross(4, 0);
        expect(
          await d.infoText(),
          first,
          reason: 'движение к первой точке $id',
        );
        await d.tapPoint(0);
        expect(
          await d.infoText(),
          chartSelectHint,
          reason: 'повтор снимает выбор $id',
        );
        expect(await d.checkSelection(title: title), isEmpty, reason: id);
        expect(
          await d.infoText(),
          chartSelectHint,
          reason: 'после проверки выбор снят $id',
        );
        await d.back();
      }
      handle.dispose();
    },
  );

  group(
    'список должников: строка корзины, второй уровень, возврат на родителя',
    () {
      testWidgets(
        'rowHasChevron, rowSemantics, openRow, titleText, backToParent',
        (tester) async {
          final handle = tester.ensureSemantics();
          final d = await openCharts(tester);
          await d.open('receivables');
          expect(await d.rowHasChevron(0), isTrue);
          final sem = await d.rowSemantics(0);
          expect(sem.isButton, isTrue);
          expect(sem.hint, 'Открыть список');
          expect(sem.label, contains('Не просрочено'));
          await d.openRow(0);
          expect(await d.titleText(), 'Не просрочено');
          expect(await d.backLabelText(), 'Кто должен');
          // строки списка должников без шеврона и не кнопки
          expect(await d.rowHasChevron(0), isFalse);
          expect((await d.rowSemantics(0)).isButton, isFalse);
          await d.backToParent();
          expect(await d.titleText(), 'Кто должен');
          expect(await d.backLabelText(), 'Графики');
          await d.back();
          handle.dispose();
        },
      );

      // Родитель после «назад» стоит там, где его оставили: прокрученным вниз, и его заголовок в ленивом списке не построен.
      Future<DetailReader> openScrolledParent(WidgetTester tester) async {
        final d = await openCharts(
          tester,
          scale: 2.0,
          size: const Size(402, 360),
        );
        await d.open('receivables');
        await d.bottom();
        expect(
          find.byKey(const Key('detail-title')),
          findsNothing,
          reason: 'предусловие: заголовок «Кто должен» прокручен и не построен',
        );
        await d.openRow(2);
        return d;
      }

      testWidgets(
        'предусловие: без помощника после «назад» родитель прокручен вниз, заголовка нет',
        (tester) async {
          await openScrolledParent(tester);
          await tester.tap(find.byKey(const Key('detail-back')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('detail-title')),
            findsNothing,
            reason: 'так выглядел сбой слоёв 1 и 5: родитель вернулся, но заголовок не построен',
          );
        },
      );

      testWidgets(
        'backToParent: родитель восстановлен прокрученным вниз — показывает его и проверяет, что это «Кто должен»',
        (tester) async {
          final d = await openScrolledParent(tester);
          await d.backToParent(parentTitle: 'Кто должен');
          expect(await d.titleText(), 'Кто должен');
          expect(await d.backLabelText(), 'Графики');
        },
      );

      testWidgets(
        'backToParent падает, если показана не та деталь (ожидался другой заголовок)',
        (tester) async {
          final d = await openScrolledParent(tester);
          Object? error;
          try {
            await d.backToParent(parentTitle: 'Платежи на 30 дней');
          } on TestFailure catch (e) {
            error = e;
          }
          expect(error, isNotNull);
          expect(error.toString(), contains('не та деталь'));
        },
      );

      testWidgets(
        'openRow падает на строке без перехода, backToParent — когда родителя нет',
        (tester) async {
          final d = await openCharts(tester);
          await d.open('payments');
          Object? error;
          try {
            await d.openRow(0);
          } on TestFailure catch (e) {
            error = e;
          }
          expect(
            error,
            isNotNull,
            reason: 'строка недели платежей никуда не ведёт',
          );
          error = null;
          try {
            await d.backToParent();
          } on TestFailure catch (e) {
            error = e;
          }
          expect(
            error,
            isNotNull,
            reason: 'с платежей «назад» уводит на вкладку, а не в родительскую деталь',
          );
        },
      );
    },
  );

  group(
    'backToParent на выдуманных экранах: каждое условие проверки ловится',
    () {
      Widget detail(String title, String backTo) => ChartDetailPage(
        title: title,
        onRefresh: () async {},
        back: DetailBack(
          label: 'Назад',
          semanticLabel: 'Назад',
          fallbackPath: backTo,
        ),
        children: const [],
      );

      /// Экран `/child` («Дочерняя»), «назад» с него ведёт на [backTo]; страница `/parent` строится функцией [parent].
      Future<DetailReader> pumpFake(
        WidgetTester tester, {
        required String backTo,
        required Widget Function() parent,
      }) async {
        final router = GoRouter(
          initialLocation: '/child',
          routes: [
            GoRoute(
              path: '/child',
              builder: (_, _) => detail('Дочерняя', backTo),
            ),
            GoRoute(path: '/parent', builder: (_, _) => parent()),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          MaterialApp.router(theme: buildAppTheme(), routerConfig: router),
        );
        await tester.pumpAndSettle();
        return readerFor(tester);
      }

      Future<String?> failure(Future<void> Function() call) async {
        try {
          await call();
        } on TestFailure catch (e) {
          return e.message;
        }
        return null;
      }

      testWidgets('родитель показан: проходит', (tester) async {
        final d = await pumpFake(
          tester,
          backTo: '/parent',
          parent: () => detail('Родитель', '/child'),
        );
        expect(
          await failure(() => d.backToParent(parentTitle: 'Родитель')),
          isNull,
        );
      });

      testWidgets('«назад» никуда не привело (тот же экран): падение', (
        tester,
      ) async {
        final d = await pumpFake(
          tester,
          backTo: '/child',
          parent: () => detail('Родитель', '/child'),
        );
        expect(
          await failure(() => d.backToParent()),
          contains('родительская деталь не показана'),
        );
      });

      testWidgets('на родителе осталась панель вкладок: падение', (
        tester,
      ) async {
        final d = await pumpFake(
          tester,
          backTo: '/parent',
          parent: () => Column(
            children: [
              Expanded(child: detail('Родитель', '/child')),
              Material(
                child: AppNavBar(
                  destinations: appDestinations,
                  currentIndex: 0,
                  onSelect: (_) {},
                ),
              ),
            ],
          ),
        );
        expect(
          await failure(() => d.backToParent()),
          contains('панель вкладок'),
        );
      });

      testWidgets('на экране два заголовка деталей: падение', (tester) async {
        final d = await pumpFake(
          tester,
          backTo: '/parent',
          parent: () => Column(
            children: [
              Expanded(child: detail('Родитель', '/child')),
              Expanded(child: detail('Ещё один', '/child')),
            ],
          ),
        );
        expect(
          await failure(() => d.backToParent()),
          contains('нет родительской детали'),
        );
      });
    },
  );

  group(
    'проверка слоя 5: подпись «назад» зависит от того, откуда открыта деталь',
    () {
      testWidgets(
        'деталь с «Обзора»: «Назад к обзору» проходит, подпись «Назад к графикам» — замечание',
        (tester) async {
          final handle = tester.ensureSemantics();
          await pumpShell(tester, charts: ChartsFixture());
          final d = readerFor(tester);
          await tester.tap(find.byKey(const Key('balance-card')));
          await tester.pumpAndSettle();
          expect(
            await d.check(
              title: 'Деньги на счёте',
              backLabel: 'Назад к обзору',
            ),
            isEmpty,
          );
          final wrong = await d.check(title: 'Деньги на счёте');
          expect(wrong.single, contains('Назад к графикам'));
          handle.dispose();
        },
      );

      testWidgets(
        'список должников: «Назад к «Кто должен»» проходит, остальные подписи — замечание',
        (tester) async {
          final handle = tester.ensureSemantics();
          final d = await openCharts(tester);
          await d.open('receivables');
          await d.openRow(0);
          expect(
            await d.check(
              title: 'Не просрочено',
              backLabel: 'Назад к «Кто должен»',
            ),
            isEmpty,
          );
          expect(
            (await d.check(title: 'Не просрочено')).single,
            contains('Назад к графикам'),
          );
          handle.dispose();
        },
      );
    },
  );

  group('деталь, открытая с «Обзора»', () {
    testWidgets('expectOpened, заголовок, подпись «назад» — «Обзор», возврат', (
      tester,
    ) async {
      await pumpShell(tester, charts: ChartsFixture());
      final d = readerFor(tester);
      await tester.tap(find.byKey(const Key('balance-card')));
      await tester.pumpAndSettle();
      await d.expectOpened();
      expect(await d.titleText(), 'Деньги на счёте');
      expect(await d.backLabelText(), 'Обзор');
      await d.back();
      expect(find.byKey(const Key('overview-title')), findsOneWidget);
    });

    testWidgets('деталь из «Графиков»: подпись «назад» — «Графики»', (
      tester,
    ) async {
      final d = await openCharts(tester);
      await d.open('profit');
      await d.expectOpened();
      expect(await d.backLabelText(), 'Графики');
    });

    testWidgets('expectOpened падает, когда детали нет', (tester) async {
      final d = await openCharts(tester);
      Object? error;
      try {
        await d.expectOpened();
      } on TestFailure catch (e) {
        error = e;
      }
      expect(error, isNotNull, reason: 'на вкладке нет детали');
    });

    testWidgets('expectClosed: детали нет — тихо, деталь открыта — падение', (
      tester,
    ) async {
      final d = await openCharts(tester);
      d.expectClosed();
      await d.open('balance');
      Object? error;
      try {
        d.expectClosed();
      } on TestFailure catch (e) {
        error = e;
      }
      expect(error, isNotNull);
    });
  });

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

    testWidgets('строка выбранной точки в дереве семантики — замечание', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: ChartDetailPage(
            title: 'Заголовок',
            onRefresh: () async {},
            children: [
              const ChartSemantics(speech: 'Раз', child: Text('а')),
              DetailCard(
                key: const Key('detail-chart'),
                title: 'График',
                children: [
                  ChartPointSelector(
                    texts: const ['Июль: 1', 'Август: 2'],
                    builder: (context, selected, onTap, onDrag) => Semantics(
                      // утечка: выбранное значение читается экранным диктором
                      label: selected == null ? null : 'Июль: 1',
                      child: LineChartView(
                        values: const [100000, 200000],
                        labels: const ['июл', 'авг'],
                        partialLast: false,
                        selectedIndex: selected,
                        onTapIndex: onTap,
                        onDragIndex: onDrag,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final problems = await readerFor(tester)
          .checkSelection(title: 'Заголовок');
      expect(
        problems.any((p) => p.contains('попала в дерево семантики')),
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
