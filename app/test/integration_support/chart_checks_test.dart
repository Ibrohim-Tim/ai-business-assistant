import 'dart:async';

import 'package:app/app/theme.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/core/format/money.dart' show formatKopecks;
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:app/features/charts/ui/charts_messages.dart'
    show chartSelectHint, monthYearText, partialSuffix;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../integration_test/support/chart_checks.dart';
import '../features/charts/ui/charts_screen_test.dart'
    show card, cardIds, cardTitles, pumpCharts;
import '../support/charts_fixture.dart';
import '../support/roboto.dart';

// Проверки слоя 5 для «Графиков» (integration_test/support/chart_checks.dart) на настоящем экране с образцами: сами проверки
// должны проходить на правильном экране и ловить неправильные карточки, иначе на симуляторе они ничего не доказывают.

Future<void> reveal(WidgetTester tester, String id) =>
    revealChartCard(tester, card(id), name: id, settle: tester.pumpAndSettle);

void main() {
  setUpAll(() {
    registerFallbackValue(0);
  });
  setUpAll(loadRoboto);

  test('цвета графиков: расчётом не светлее 3:1 (линии, столбцы, контур) и 4,5:1 (подписи осей)', () {
    expect(chartColorProblems(), isEmpty);
  });

  for (final scale in [1.0, 2.0, 3.12]) {
    testWidgets('все шесть карточек проходят проверку на масштабе $scale', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpCharts(tester, ChartsFixture(), scale: scale);
      for (var i = 0; i < cardIds.length; i++) {
        // список ленивый: на крупном шрифте нижние карточки строятся, когда до них докрутили
        await reveal(tester, cardIds[i]);
        expect(
          checkChartCard(tester, card(cardIds[i]), title: cardTitles[i]),
          isEmpty,
          reason: cardIds[i],
        );
      }
      expect(chartSemanticsNodeCount(tester), greaterThanOrEqualTo(1));
      handle.dispose();
    });
  }

  testWidgets(
    'карточка с ошибкой вместо данных: замечание (нет подписи карточки)',
    (tester) async {
      final handle = tester.ensureSemantics();
      final f = ChartsFixture()..agingThrows(const ApiNetworkError());
      await pumpCharts(tester, f);
      final problems = checkChartCard(
        tester,
        card('receivables'),
        title: 'Кто должен',
      );
      expect(problems.single, contains('нет данных или ошибка'));
      expect(chartSemanticsNodeCount(tester), 5);
      handle.dispose();
    },
  );

  testWidgets('карточки нет на экране — замечание', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpCharts(tester, ChartsFixture());
    expect(
      checkChartCard(tester, find.byKey(const Key('chart-none')), title: 'Нет'),
      isNotEmpty,
    );
    handle.dispose();
  });

  Future<void> pumpFake(
    WidgetTester tester, {
    required Widget title,
    required Widget body,
    String speech = 'Подпись для чтения вслух.',
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Container(
            key: const Key('fake'),
            child: Column(
              children: [
                title,
                ChartSemantics(speech: speech, child: body),
              ],
            ),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'заголовок без пометки «заголовок» и светлый текст внутри карточки — замечания',
    (tester) async {
      final handle = tester.ensureSemantics();
      await pumpFake(
        tester,
        title: const Text('Заголовок'),
        body: const Text('Бледный', style: TextStyle(color: Color(0xFFCCCCCC))),
      );
      final problems = checkChartCard(
        tester,
        find.byKey(const Key('fake')),
        title: 'Заголовок',
      );
      expect(
        problems.any((p) => p.contains('не помечен как заголовок')),
        isTrue,
        reason: '$problems',
      );
      expect(
        problems.any((p) => p.contains('нужно не меньше 4.5:1')),
        isTrue,
        reason: '$problems',
      );
      handle.dispose();
    },
  );

  testWidgets('пустая подпись для чтения — замечание', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpFake(
      tester,
      title: Semantics(header: true, child: const Text('Заголовок')),
      body: const Text('Текст', style: TextStyle(color: Color(0xFF111111))),
      speech: '  ',
    );
    final problems = checkChartCard(
      tester,
      find.byKey(const Key('fake')),
      title: 'Заголовок',
    );
    expect(
      problems.any((p) => p.contains('пуста')),
      isTrue,
      reason: '$problems',
    );
    handle.dispose();
  });

  group('revealChartCard: карточка в любом положении прокрутки', () {
    ScrollPosition position(WidgetTester tester) =>
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;

    Future<void> pumpSmall(WidgetTester tester, double scale) =>
        // низкое окно: список прокручивается, нижние и верхние карточки не построены
        pumpCharts(tester, ChartsFixture(), height: 700, scale: scale);

    void expectShown(WidgetTester tester, String id) {
      expect(card(id), findsOneWidget, reason: 'карточка «$id» построена');
      final window = tester.getRect(find.byType(Scrollable).first);
      expect(
        tester.getRect(card(id)).overlaps(window),
        isTrue,
        reason: 'карточка «$id» видна в окне списка',
      );
    }

    for (final scale in [1.0, 2.0, 3.12]) {
      testWidgets('список внизу, нужна карточка сверху (масштаб $scale)', (
        tester,
      ) async {
        await pumpSmall(tester, scale);
        position(tester).jumpTo(position(tester).maxScrollExtent);
        await tester.pumpAndSettle();
        expect(
          card('balance'),
          findsNothing,
          reason: 'предусловие: верхняя карточка не построена (ленивый список)',
        );
        await reveal(tester, 'balance');
        expectShown(tester, 'balance');
      });

      testWidgets('список наверху, нужна карточка снизу (масштаб $scale)', (
        tester,
      ) async {
        await pumpSmall(tester, scale);
        position(tester).jumpTo(0);
        await tester.pumpAndSettle();
        expect(
          card('payments'),
          findsNothing,
          reason: 'предусловие: нижняя карточка не построена (ленивый список)',
        );
        await reveal(tester, 'payments');
        expectShown(tester, 'payments');
      });

      testWidgets(
        'любой порядок вызовов даёт тот же результат (масштаб $scale)',
        (tester) async {
          await pumpSmall(tester, scale);
          const order = [
            'payments',
            'balance',
            'profit',
            'receivables',
            'balance',
            'balance',
            'income-expenses',
            'payments',
            'expenses',
            'profit',
          ];
          for (final id in order) {
            await reveal(tester, id);
            expectShown(tester, id);
            expect(tester.takeException(), isNull);
          }
        },
      );
    }

    // `expectLater` вокруг кода с `tester.pump` конфликтует с охраной tester: падение ловим try/catch
    Future<String> failureOf(Future<void> Function() body) async {
      try {
        await body();
      } on TestFailure catch (error) {
        return error.message ?? '';
      }
      return '';
    }

    testWidgets(
      'нет такой карточки: падение называет её и положение прокрутки',
      (tester) async {
        await pumpSmall(tester, 1.0);
        final message = await failureOf(
          () => revealChartCard(
            tester,
            card('none'),
            name: 'карточка-призрак',
            settle: tester.pumpAndSettle,
          ),
        );
        expect(message, contains('карточка-призрак'));
        expect(message, contains('прокрутка'));
        expect(message, contains('докручен до низа'));
      },
    );

    testWidgets(
      'цикл ограничен: число шагов не больше предела, падение а не зависание',
      (tester) async {
        await pumpSmall(tester, 1.0);
        var settles = 0;
        final message = await failureOf(
          () => revealChartCard(
            tester,
            card('none'),
            name: 'призрак',
            settle: () async {
              settles++;
              await tester.pumpAndSettle();
            },
          ),
        );
        expect(message, isNotEmpty);
        expect(settles, lessThanOrEqualTo(revealChartMaxSteps + 2));
      },
    );
  });

  group('ChartReader: читает только из показанной карточки', () {
    ChartReader reader(WidgetTester tester) =>
        ChartReader(tester, tester.pumpAndSettle);

    ScrollPosition position(WidgetTester tester) =>
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;

    Future<void> pumpSmall(WidgetTester tester, double scale) =>
        pumpCharts(tester, ChartsFixture(), height: 700, scale: scale);

    // на масштабе 3.12 линий и столбцов нет (список значений), поэтому график читаем на 1.0 и 2.0
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'виджет карточки выше построенной области: сначала показ, потом чтение (масштаб $scale)',
        (tester) async {
          await pumpSmall(tester, scale);
          final r = reader(tester);
          await r.show('profit');
          await r.show('payments');
          expect(
            card('balance'),
            findsNothing,
            reason: 'предусловие: карточка «Деньги на счёте» не построена',
          );
          final line = await r.widget<LineChartView>('balance');
          expect(line.values, isNotEmpty);
          // и ниже: после чтения верхней карточки нужна самая нижняя
          expect(card('payments'), findsNothing);
          final bars = await r.widget<BarChartView>('payments');
          expect(bars.groups, isNotEmpty);
        },
      );
    }

    testWidgets('expectIn и points показывают карточку сами', (tester) async {
      await pumpSmall(tester, 1.0);
      final r = reader(tester);
      position(tester).jumpTo(position(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      expect(card('balance'), findsNothing);
      await r.expectIn(
        'balance',
        find.byType(LineChartView),
        findsOneWidget,
        reason: 'линия',
      );
      position(tester).jumpTo(0);
      await tester.pumpAndSettle();
      expect(card('payments'), findsNothing);
      expect(await r.points('payments'), greaterThan(0));
    });

    testWidgets('topOffset растёт сверху вниз при любом порядке вызовов', (
      tester,
    ) async {
      await pumpSmall(tester, 1.0);
      final r = reader(tester);
      final byId = <String, double>{};
      for (final id in [...cardIds.reversed, ...cardIds]) {
        byId[id] = await r.topOffset(id);
      }
      for (var i = 1; i < cardIds.length; i++) {
        expect(
          byId[cardIds[i]]! > byId[cardIds[i - 1]]!,
          isTrue,
          reason: cardIds[i],
        );
      }
    });

    testWidgets(
      'lastBottomAtEnd: список дошёл до конца, низ карточки платежей виден',
      (tester) async {
        await pumpSmall(tester, 2.0);
        final r = reader(tester);
        position(tester).jumpTo(0);
        await tester.pumpAndSettle();
        final bottom = await r.lastBottomAtEnd();
        expect(position(tester).pixels, position(tester).maxScrollExtent);
        expect(bottom, lessThanOrEqualTo(tester.view.physicalSize.height));
      },
    );

    testWidgets(
      'expectRow: строка месяца списка значений (крупный шрифт) читается после показа',
      (tester) async {
        await pumpSmall(tester, 3.12);
        final r = reader(tester);
        await r.show('payments');
        expect(card('balance'), findsNothing);
        final last = sampleBalance().points.last;
        await r.expectRow('balance', monthYearText(last.key) + partialSuffix, [
          formatKopecks(last.valueKopecks!),
        ], reason: 'остаток последнего месяца');
      },
    );

    testWidgets('check показывает карточку и проверяет её', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpSmall(tester, 1.0);
      final r = reader(tester);
      position(tester).jumpTo(position(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      expect(card('balance'), findsNothing);
      expect(await r.check('balance', title: cardTitles[0]), isEmpty);
      handle.dispose();
    });

    const withArea = ['balance', 'income-expenses', 'profit', 'payments'];

    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'выбор точки: нажатие, повтор, движение читаются в любом положении списка (масштаб $scale)',
        (tester) async {
          await pumpSmall(tester, scale);
          final r = reader(tester);
          for (final id in withArea) {
            // каждый раз уводим список к самому низу или самому верху, чтобы нужная карточка была не построена
            position(
              tester,
            ).jumpTo(id == 'payments' ? 0 : position(tester).maxScrollExtent);
            await tester.pumpAndSettle();
            expect(await r.hasChartArea(id), isTrue, reason: id);
            expect(await r.infoText(id), chartSelectHint, reason: id);
            await r.tapPoint(id, 0);
            final first = await r.infoText(id);
            expect(first, isNot(chartSelectHint), reason: id);
            await r.tapPoint(id, 0);
            expect(
              await r.infoText(id),
              chartSelectHint,
              reason: 'повтор снимает $id',
            );
            await r.tapPoint(id, 4);
            final fifth = await r.infoText(id);
            expect(fifth, isNot(anyOf(first, chartSelectHint)), reason: id);
            await r.dragAcross(id, 4, 0);
            expect(
              await r.infoText(id),
              first,
              reason: 'движение к первой $id',
            );
            expect(tester.takeException(), isNull);
          }
        },
      );
    }

    testWidgets('при крупном шрифте области выбора нет: hasChartArea ложь', (
      tester,
    ) async {
      await pumpSmall(tester, 3.12);
      final r = reader(tester);
      for (final id in withArea) {
        expect(await r.hasChartArea(id), isFalse, reason: id);
      }
    });

    testWidgets(
      'checkSelection проходит на всех четырёх графиках и снимает выбор',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpSmall(tester, 1.0);
        final r = reader(tester);
        for (var i = 0; i < cardIds.length; i++) {
          final id = cardIds[i];
          if (!withArea.contains(id)) continue;
          expect(
            await r.checkSelection(id, title: cardTitles[i]),
            isEmpty,
            reason: id,
          );
          expect(
            await r.infoText(id),
            chartSelectHint,
            reason: 'выбор снят: $id',
          );
        }
        handle.dispose();
      },
    );
  });

  group('счёт запросов графиков по метрикам', () {
    Map<String, int> counts({
      int balance = 0,
      int cashflow = 0,
      int expenses = 0,
      int receivables = 0,
      int payments = 0,
    }) => {
      'balance': balance,
      'cashflow': cashflow,
      'expenses': expenses,
      'receivables': receivables,
      'payments': payments,
    };

    test('сошлось: null', () {
      expect(
        chartCountsMismatch(
          counts(balance: 5, expenses: 2),
          counts(
            balance: 8,
            cashflow: 3,
            expenses: 3,
            receivables: 1,
            payments: 1,
          ),
          {
            'balance': 3,
            'cashflow': 3,
            'expenses': 1,
            'receivables': 1,
            'payments': 1,
          },
        ),
        isNull,
      );
    });

    test('лишний запрос расходов: сообщение называет метрику и числа, без значений', () {
      final message = chartCountsMismatch(counts(), counts(expenses: 2), const {
        'expenses': 1,
      })!;
      expect(message, contains('expenses 2/1'));
      expect(message, contains('не сошлись: expenses'));
      expect(message, contains('balance 0/0'));
      expect(message, isNot(contains('kopecks')));
    });

    test('метрика без записи в ожидании ждёт 0; не хватает запроса — тоже расхождение', () {
      expect(
        chartCountsMismatch(counts(), counts(payments: 1), const {})!,
        contains('не сошлись: payments'),
      );
      expect(
        chartCountsMismatch(counts(), counts(), const {'balance': 1})!,
        contains('balance 0/1'),
      );
    });

    test('несколько метрик сразу перечислены в порядке графиков', () {
      final message = chartCountsMismatch(
        counts(),
        counts(balance: 1, payments: 2),
        const {},
      )!;
      expect(message, contains('не сошлись: balance, payments'));
    });

    test('счёт запрашивается у хоста по имени charts_<метрика>', () async {
      final asked = <String>[];
      final got = await chartRequestCounts((name) async {
        asked.add(name);
        return asked.length;
      });
      expect(asked, [
        'charts_balance',
        'charts_cashflow',
        'charts_expenses',
        'charts_receivables',
        'charts_payments',
        'charts_debtors',
      ]);
      expect(got['payments'], 5);
      expect(got['debtors'], 6);
    });
  });

  group('состояние вкладки: что ещё грузится и что с ошибкой', () {
    testWidgets('идёт загрузка — все пять в списке «грузятся»', (tester) async {
      final f = ChartsFixture();
      when(() => f.api.balance(months: any(named: 'months')))
          .thenAnswer((_) => Completer<BalanceChart>().future);
      when(() => f.api.cashflow(months: any(named: 'months')))
          .thenAnswer((_) => Completer<CashflowChart>().future);
      when(f.api.expensesByCategory)
          .thenAnswer((_) => Completer<ExpensesChart>().future);
      when(f.api.receivablesAging)
          .thenAnswer((_) => Completer<AgingChart>().future);
      when(f.api.payments30d)
          .thenAnswer((_) => Completer<PaymentsChart>().future);
      await pumpCharts(tester, f, settle: false);
      final s = chartsLoadState(tester);
      expect(s.loading.length, 5);
      expect(s.failed, isEmpty);
    });

    testWidgets('всё загружено — списки пусты', (tester) async {
      await pumpCharts(tester, ChartsFixture());
      final s = chartsLoadState(tester);
      expect(s.loading, isEmpty);
      expect(s.failed, isEmpty);
    });

    testWidgets('ошибка одной карточки — только она в «с ошибкой»', (
      tester,
    ) async {
      final f = ChartsFixture()..paymentsThrows(const ApiNetworkError());
      await pumpCharts(tester, f);
      final s = chartsLoadState(tester);
      expect(s.failed, ['платежи']);
      expect(s.loading, isEmpty);
    });
  });
}
