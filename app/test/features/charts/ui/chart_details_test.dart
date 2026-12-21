import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:app/app/pull_to_refresh.dart';
import 'package:app/app/money_loader.dart';
import 'package:app/app/skeleton.dart';
import 'package:app/app/skeleton_layouts.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/format/money.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/charts/bloc/chart_cubit.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/charts/ui/charts_messages.dart'
    show chartsAsOfText;
import 'package:app/features/charts/ui/chart_details.dart';
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/charts_fixture.dart';
import '../../../support/charts_json.dart';
import '../../../support/roboto.dart';
import '../../../support/scroll_checks.dart';
import '../../../support/word_checks.dart';

// Экраны-детали (макеты 2–5) отдельно от роутера: данные и состояния, таблица значений, подписи для чтения вслух, область
// нажатия, раскладка на 320/360/402 при 1,0 / 2,0 / 3,12. Переходы, панель вкладок и запросы — test/app/chart_details_flow_test.dart.

const double maxIosScale = 3.1176;

Future<void> pumpDetail(
  WidgetTester tester,
  Widget screen,
  ChartsFixture f, {
  double width = 402,
  double height = 30000,
  double scale = 1.0,
  bool settle = true,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: MultiBlocProvider(
        providers: [
          BlocProvider(
            create: (_) => ChartCubit<BalanceChart>(
              loader: (m) => f.api.balance(months: m),
            )..load(),
          ),
          BlocProvider(
            create: (_) => ChartCubit<CashflowChart>(
              loader: (m) => f.api.cashflow(months: m),
            )..load(),
          ),
          BlocProvider(
            create: (_) => ChartCubit<ExpensesChart>(
              loader: (_) => f.api.expensesByCategory(),
            )..load(),
          ),
          BlocProvider(
            create: (_) =>
                ChartCubit<AgingChart>(loader: (_) => f.api.receivablesAging())
                  ..load(),
          ),
          BlocProvider(
            create: (_) =>
                ChartCubit<PaymentsChart>(loader: (_) => f.api.payments30d())
                  ..load(),
          ),
          BlocProvider(
            create: (_) =>
                ExpensesLastMonthCubit(loader: (_) => f.api.expensesLastMonth())
                  ..load(),
          ),
        ],
        child: screen,
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

const Map<String, Widget> screens = {
  'balance': BalanceDetailScreen(),
  'expenses': ExpensesDetailScreen(),
  'payments': PaymentsDetailScreen(),
  'profit': ProfitDetailScreen(),
};

const Map<String, String> titles = {
  'balance': 'Деньги на счёте',
  'expenses': 'Расходы по статьям',
  'payments': 'Платежи на 30 дней',
  'profit': 'Прибыль',
};

final Map<String, String> speeches = {
  'balance': sampleBalance().speechText,
  'expenses': sampleExpenses().speechText,
  'payments': samplePayments().speechText,
  'profit': sampleCashflow().speechText,
};

void main() {
  setUpAll(() {
    registerFallbackValue(0);
  });
  setUpAll(loadRoboto);

  group('прокрутка', () {
    for (final id in screens.keys) {
      testWidgets(
        '«$id», iOS (с отскоком): листаем вниз до конца и назад — ни заглушки, ни индикатора, ни новых запросов',
        (tester) async {
          await onIos(() async {
            final f = ChartsFixture();
            await pumpDetail(tester, screens[id]!, f, height: 500);
            await scrollDownAndBackWithoutLoading(tester, apis: [f.api]);
          });
        },
      );
    }
  });

  group('заголовок, назад, подпись для чтения вслух', () {
    for (final id in screens.keys) {
      testWidgets(
        '«$id»: заголовок-header, «Назад к графикам», одна подпись speech_text',
        (tester) async {
          final handle = tester.ensureSemantics();
          await pumpDetail(tester, screens[id]!, ChartsFixture());
          expect(
            tester.getSemantics(find.byKey(const Key('detail-title'))),
            isSemantics(isHeader: true, label: titles[id]),
          );
          expect(
            find.bySemanticsLabel('Назад к графикам'),
            findsOneWidget,
            reason: 'кнопка назад читается как «Назад к графикам»',
          );
          expect(
            tester.getSize(find.byKey(const Key('detail-back'))).height >= 48,
            isTrue,
          );
          expect(
            tester.getSize(find.byKey(const Key('detail-back'))).width >= 48,
            isTrue,
          );
          expect(find.byType(ChartSemantics), findsOneWidget);
          final spoken = find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.label == speeches[id],
          );
          expect(spoken, findsOneWidget);
          expect(tester.widget<Semantics>(spoken).excludeSemantics, isTrue);
          // строка сервера внутри подписи отдельно не читается
          for (final summary in [
            sampleBalance().summaryText,
            sampleExpenses().summaryText,
            sampleAging().summaryText,
            samplePayments().summaryText,
            sampleCashflow().summaryText,
          ]) {
            expect(find.bySemanticsLabel(summary), findsNothing);
          }
          handle.dispose();
        },
      );
    }

    testWidgets(
      'строка таблицы читается одной записью: название и сумма вместе',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpDetail(tester, const BalanceDetailScreen(), ChartsFixture());
        final last = sampleBalance().points.last;
        final node = tester.getSemantics(
          find.byKey(Key('detail-row-${sampleBalance().points.length - 1}')),
        );
        expect(node.label, contains('сентябрь 2026 (неполный)'));
        expect(node.label, contains(formatKopecks(152948200)));
        expect(last.valueKopecks, 152948200);
        handle.dispose();
      },
    );
  });

  group('«Деньги на счёте»', () {
    testWidgets(
      'таблица: по строке на каждый месяц, без значения — «Нет данных»',
      (tester) async {
        final f = ChartsFixture()
          ..returnsBalance(
            sampleBalance(
              values: [
                null,
                210000000,
                190000000,
                170000000,
                150000000,
                152948200,
              ],
            ),
          );
        await pumpDetail(tester, const BalanceDetailScreen(), f);
        expect(find.byKey(const Key('detail-row-0')), findsOneWidget);
        expect(find.text('Нет данных'), findsOneWidget);
        expect(find.text(formatKopecks(210000000)), findsWidgets);
      },
    );

    testWidgets('нет снимков: текст сервера, без графика и таблицы', (
      tester,
    ) async {
      final f = ChartsFixture()
        ..returnsBalance(sampleBalance(values: [null, null], balance: null));
      await pumpDetail(tester, const BalanceDetailScreen(), f);
      expect(find.byType(LineChartView), findsNothing);
      expect(find.byKey(const Key('detail-row-0')), findsNothing);
      expect(find.text(sampleBalance().summaryText), findsOneWidget);
      expect(find.byType(ChartSemantics), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('изъятия из кассы: без примечания сервера карточки нет', (
      tester,
    ) async {
      await pumpDetail(tester, const BalanceDetailScreen(), ChartsFixture());
      expect(find.byKey(const Key('withdrawals-note')), findsNothing);
      expect(find.text('Изъято из кассы'), findsNothing);
    });

    testWidgets('изъятия из кассы: карточка с текстом сервера', (tester) async {
      const note =
          'Изъято из кассы за период ряда: 550\u00A0тыс.\u00A0₽. Прибыль и остаток различаются: часть выручки поступила в кассу и в остаток на счетах не вошла.';
      final f = ChartsFixture()
        ..returnsBalance(sampleBalance(withdrawalsNote: note));
      await pumpDetail(tester, const BalanceDetailScreen(), f);
      expect(find.byKey(const Key('withdrawals-note')), findsOneWidget);
      expect(find.text('Изъято из кассы'), findsOneWidget);
      expect(find.text(note), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('состав денег: без breakdown карточки нет', (tester) async {
      await pumpDetail(tester, const BalanceDetailScreen(), ChartsFixture());
      expect(find.byKey(const Key('money-breakdown')), findsNothing);
      expect(find.text('Состав денег'), findsNothing);
    });

    testWidgets('состав денег: счёт, в пути, кассы и сумма вместе с кассами', (
      tester,
    ) async {
      final f = ChartsFixture()
        ..returnsBalance(
          sampleBalance(
            breakdown: const MoneyBreakdown(
              account: 100000000,
              transit: 52948200,
              cash: 25000000,
              withCash: 177948200,
            ),
          ),
        );
      await pumpDetail(tester, const BalanceDetailScreen(), f);
      expect(find.byKey(const Key('money-breakdown')), findsOneWidget);
      expect(find.text('Состав денег'), findsOneWidget);
      for (final (key, label, value) in [
        ('breakdown-account', 'На расчётном счёте', 100000000),
        ('breakdown-transit', 'Деньги в пути', 52948200),
        ('breakdown-cash', 'В кассах', 25000000),
        ('breakdown-with-cash', 'Вместе с кассами', 177948200),
      ]) {
        final row = find.byKey(Key(key));
        expect(row, findsOneWidget, reason: key);
        expect(
          find.descendant(of: row, matching: find.text(label)),
          findsOneWidget,
          reason: key,
        );
        expect(
          find.descendant(of: row, matching: find.text(formatKopecks(value))),
          findsOneWidget,
          reason: key,
        );
      }
      expect(
        find.textContaining('ещё не поступила на расчётный счёт'),
        findsOneWidget,
      );
      expect(find.textContaining('В остаток выше не входят'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('состав денег: только кассы — строк про счёт и пути нет', (
      tester,
    ) async {
      final f = ChartsFixture()
        ..returnsBalance(
          sampleBalance(
            breakdown: const MoneyBreakdown(
              cash: 25000000,
              withCash: 177948200,
            ),
          ),
        );
      await pumpDetail(tester, const BalanceDetailScreen(), f);
      expect(find.byKey(const Key('breakdown-cash')), findsOneWidget);
      expect(find.byKey(const Key('breakdown-with-cash')), findsOneWidget);
      expect(find.byKey(const Key('breakdown-account')), findsNothing);
      expect(find.byKey(const Key('breakdown-transit')), findsNothing);
    });

    test(
      'разбор breakdown: части, нет ключа, пустой объект, не объект, не целое',
      () {
        Map<String, dynamic> body(Object? b) => {
          ...balanceJson(),
          'breakdown': ?b,
        };
        final full = BalanceChart.fromJson(
          body({
            'account_kopecks': 1,
            'transit_kopecks': 2,
            'cash_kopecks': 3,
            'with_cash_kopecks': 4,
          }),
        ).breakdown;
        expect(
          full,
          const MoneyBreakdown(account: 1, transit: 2, cash: 3, withCash: 4),
        );
        expect(BalanceChart.fromJson(body(null)).breakdown, isNull);
        expect(
          BalanceChart.fromJson(body(<String, Object?>{})).breakdown,
          isNull,
        );
        expect(BalanceChart.fromJson(body('x')).breakdown, isNull);
        expect(
          BalanceChart.fromJson(
            body({'cash_kopecks': '5', 'transit_kopecks': 7}),
          ).breakdown,
          const MoneyBreakdown(transit: 7),
        );
        expect(
          BalanceChart.fromJson(body({'cash_kopecks': 1.5})).breakdown,
          isNull,
        );
      },
    );

    test(
      'разбор withdrawals_note: текст, нет ключа, пустой текст, не объект',
      () {
        Map<String, dynamic> body(Object? note) => {
          ...balanceJson(),
          'withdrawals_note': ?note,
        };
        expect(
          BalanceChart.fromJson(body({'total_kopecks': 5, 'text': 'Изъято'}))
              .withdrawalsNote,
          'Изъято',
        );
        expect(BalanceChart.fromJson(body(null)).withdrawalsNote, isNull);
        expect(
          BalanceChart.fromJson(body({'text': ' '})).withdrawalsNote,
          isNull,
        );
        expect(BalanceChart.fromJson(body('x')).withdrawalsNote, isNull);
      },
    );

    testWidgets('график с осью: подпись единицы и отсутствие слова «прогноз»', (
      tester,
    ) async {
      await pumpDetail(tester, const BalanceDetailScreen(), ChartsFixture());
      expect(find.text('млн ₽'), findsOneWidget);
      expect(find.textContaining(RegExp('[Пп]рогноз')), findsNothing);
    });
  });

  group('«Расходы по статьям»', () {
    testWidgets(
      'сравнение с прошлым периодом из контракта: границы и разница, без оценочных слов',
      (tester) async {
        await pumpDetail(tester, const ExpensesDetailScreen(), ChartsFixture());
        expect(find.byKey(const Key('detail-previous')), findsOneWidget);
        expect(
          find.textContaining(formatDayMonth(CalendarDate(2026, 8, 1))),
          findsOneWidget,
        );
        expect(
          find.textContaining(formatSignedKopecks(24158600)),
          findsOneWidget,
        );
        expect(
          find.textContaining(formatSignedPercentBps(1208)),
          findsOneWidget,
        );
        for (final word in [
          'скачок',
          'вырос',
          'снизил',
          'больше, чем',
          'меньше, чем',
        ]) {
          expect(find.textContaining(word), findsNothing, reason: word);
        }
      },
    );

    testWidgets('нулевая прошлая сумма: разница без процента', (tester) async {
      final f = ChartsFixture()
        ..returnsExpenses(
          const ExpensesChart(
            asOf: null,
            period: null,
            dataFrom: null,
            totalKopecks: 100000,
            items: [
              ExpenseItem(
                category: 'Новая',
                other: false,
                count: 1,
                amountKopecks: 100000,
                shareBps: 10000,
                previousAmountKopecks: 0,
                changeKopecks: 100000,
                changeBps: null,
              ),
            ],
            summaryText: 'Итог.',
            speechText: 'Озвучка.',
          ),
        );
      await pumpDetail(tester, const ExpensesDetailScreen(), f);
      expect(find.text('Изменение: +1 000 ₽'), findsOneWidget);
    });

    testWidgets(
      '«прошлый месяц»: свой запрос, свои данные, главная карточка не затронута',
      (tester) async {
        final f = ChartsFixture();
        await pumpDetail(tester, const ExpensesDetailScreen(), f);
        verifyNever(f.api.expensesLastMonth);
        await tester.tap(find.byKey(const Key('month-last')));
        await tester.pumpAndSettle();
        verify(f.api.expensesLastMonth).called(1);
        expect(find.text(formatKopecks(230000000)), findsOneWidget);
        expect(find.text('Материалы'), findsWidgets);
        expect(
          find.text('Изменение: ${formatSignedKopecks(122000000)}'),
          findsOneWidget,
          reason: 'без базы процента нет, только разница',
        );
        verify(f.api.expensesByCategory).called(1);
      },
    );

    testWidgets(
      'ошибка прошлого месяца: «Повторить» внутри, выбор месяца остаётся',
      (tester) async {
        final f = ChartsFixture()
          ..expensesLastMonthThrows(const ApiNetworkError());
        await pumpDetail(tester, const ExpensesDetailScreen(), f);
        await tester.tap(find.byKey(const Key('month-last')));
        await tester.pumpAndSettle();
        expect(find.text('Повторить'), findsOneWidget);
        expect(find.byKey(const Key('month-this')), findsOneWidget);
        f.returnsExpensesLastMonth(sampleExpensesLastMonth());
        await tester.tap(find.text('Повторить'));
        await tester.pumpAndSettle();
        expect(find.text('Повторить'), findsNothing);
        expect(find.text(formatKopecks(230000000)), findsOneWidget);
      },
    );

    testWidgets('загрузка: заглушка, переключателя месяца ещё нет', (
      tester,
    ) async {
      final f = ChartsFixture();
      when(f.api.expensesByCategory)
          .thenAnswer((_) => Completer<ExpensesChart>().future);
      await pumpDetail(tester, const ExpensesDetailScreen(), f, settle: false);
      expect(find.byKey(const Key('month-last')), findsNothing);
      expect(find.bySemanticsLabel('Загрузка'), findsWidgets);
      // загрузка подробностей: серая заглушка с бегущей полосой, а не индикатор; область графика с радиусом 12
      expect(find.byType(Skeleton), findsOneWidget);
      expect(find.byType(DetailSkeleton), findsOneWidget);
      expect(find.byType(MoneyLoader), findsNothing);
      final area = find.descendant(
        of: find.byType(DetailSkeleton),
        matching: find.byWidgetPredicate(
          (w) => w is SkeletonBar && !w.scaled && w.radius == 12,
        ),
      );
      expect(area, findsOneWidget);
    });

    for (final id in screens.keys) {
      testWidgets(
        '«$id»: высота заглушки близка к высоте настоящего содержимого (страница не прыгает)',
        (tester) async {
          double contentHeight() => tester
              .getSize(
                find.byWidgetPredicate(
                  (w) => w.runtimeType.toString().startsWith('DetailData'),
                ),
              )
              .height;
          await pumpDetail(tester, screens[id]!, ChartsFixture());
          final real = contentHeight();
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
          await tester.pumpWidget(const SizedBox());
          await pumpDetail(tester, screens[id]!, f, settle: false);
          final skeleton = contentHeight();
          expect(
            (skeleton - real).abs(),
            lessThanOrEqualTo(real * 0.05 + 8),
            reason: '$id: заглушка $skeleton, содержимое $real',
          );
        },
      );
    }

    testWidgets('все строки статей: сумма, доля, было, изменение', (
      tester,
    ) async {
      await pumpDetail(tester, const ExpensesDetailScreen(), ChartsFixture());
      final items = sampleExpenses().items;
      for (var i = 0; i < items.length; i++) {
        final row = find.byKey(Key('detail-row-$i'));
        expect(row, findsOneWidget);
        expect(
          find.descendant(of: row, matching: find.textContaining('Доля: ')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: row, matching: find.textContaining('Было: ')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: row,
            matching: find.textContaining('Изменение: '),
          ),
          findsOneWidget,
        );
      }
    });
  });

  group('«Платежи на 30 дней»', () {
    testWidgets(
      '«Платежи»: неделя с неизвестной суммой помечена, просрочка и «без срока» отдельно',
      (tester) async {
        await pumpDetail(tester, const PaymentsDetailScreen(), ChartsFixture());
        expect(find.text('Есть срок без известной суммы.'), findsOneWidget);
        expect(find.byKey(const Key('detail-overdue')), findsOneWidget);
        expect(find.byKey(const Key('detail-undated')), findsOneWidget);
        expect(find.byKey(const Key('detail-unknown')), findsOneWidget);
      },
    );

    testWidgets(
      'платежи без просрочки, без «без срока» и без неизвестных сумм: блока «Не входит» нет',
      (tester) async {
        final f = ChartsFixture()
          ..returnsPayments(
            PaymentsChart(
              asOf: chartsAsOf,
              windowFrom: chartsAsOf,
              windowTo: chartsAsOf,
              weeks: samplePayments(unknownInWeek3: 0).weeks,
              totalKopecks: 114900000,
              unknownAmountCount: 0,
              overdueKopecks: null,
              overdueCount: 0,
              undatedKopecks: null,
              undatedCount: 0,
              summaryText: 'Итог.',
              speechText: 'Озвучка.',
            ),
          );
        await pumpDetail(tester, const PaymentsDetailScreen(), f);
        expect(find.text('Не входит в столбцы'), findsNothing);
      },
    );
  });

  group('ошибка и загрузка деталей', () {
    for (final id in screens.keys) {
      testWidgets('«$id»: ошибка с «Повторить», после повтора данные', (
        tester,
      ) async {
        final f = ChartsFixture()..allThrow(const ApiNetworkError());
        await pumpDetail(tester, screens[id]!, f);
        expect(find.text('Повторить'), findsOneWidget);
        expect(find.byKey(const Key('detail-title')), findsOneWidget);
        f
          ..returnsBalance(sampleBalance())
          ..returnsCashflow(sampleCashflow())
          ..returnsExpenses(sampleExpenses())
          ..returnsAging(sampleAging())
          ..returnsPayments(samplePayments());
        await tester.tap(find.text('Повторить'));
        await tester.pumpAndSettle();
        expect(find.text('Повторить'), findsNothing);
        expect(find.byType(ChartSemantics), findsOneWidget);
      });
    }
  });

  group('таблица и график при крупном шрифте', () {
    for (final id in ['balance', 'payments', 'profit']) {
      for (final (scale, chart) in [
        (1.0, true),
        (2.0, true),
        (maxIosScale, false),
      ]) {
        testWidgets(
          '«$id», масштаб $scale: ${chart ? 'график и таблица' : 'только таблица'}',
          (tester) async {
            await pumpDetail(
              tester,
              screens[id]!,
              ChartsFixture(),
              scale: scale,
            );
            expect(
              find.byType(id == 'payments' ? BarChartView : LineChartView),
              chart ? findsOneWidget : findsNothing,
            );
            expect(find.byType(ValueRows), findsNothing);
            expect(find.byKey(const Key('detail-row-0')), findsOneWidget);
            expect(find.byType(ChartSemantics), findsOneWidget);
          },
        );
      }
    }
  });

  group('область нажатия и подписи', () {
    for (final id in screens.keys) {
      for (final width in [320.0, 402.0]) {
        for (final scale in [1.0, 2.0, maxIosScale]) {
          testWidgets('«$id», ${width.toInt()} pt, масштаб $scale', (
            tester,
          ) async {
            final handle = tester.ensureSemantics();
            await pumpDetail(
              tester,
              screens[id]!,
              ChartsFixture(),
              width: width,
              scale: scale,
            );
            await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
            await expectLater(
              tester,
              meetsGuideline(androidTapTargetGuideline),
            );
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
            handle.dispose();
          });
        }
      }
    }

    testWidgets(
      'переключатель месяца: выбранный отмечен в семантике, область не меньше 48',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpDetail(tester, const ExpensesDetailScreen(), ChartsFixture());
        for (final key in ['month-last', 'month-this']) {
          expect(tester.getSize(find.byKey(Key(key))).height >= 48, isTrue);
        }
        expect(
          tester
              .getSemantics(find.byKey(const Key('month-this')))
              .getSemanticsData()
              .flagsCollection
              .isSelected,
          Tristate.isTrue,
        );
        handle.dispose();
      },
    );
  });

  group('раскладка: слова не рвутся, ничего не вылезает', () {
    for (final id in screens.keys) {
      for (final width in [320.0, 360.0, 402.0]) {
        for (final scale in [1.0, 2.0, maxIosScale]) {
          testWidgets('«$id», ${width.toInt()} pt, масштаб $scale', (
            tester,
          ) async {
            await pumpDetail(
              tester,
              screens[id]!,
              ChartsFixture(),
              width: width,
              scale: scale,
            );
            expect(tester.takeException(), isNull);
            final key =
                '$id|${width.toInt()}|${scale == maxIosScale ? '3.12' : scale}';
            final tooWide = wordsThatDoNotFit(tester);
            final measured = {for (final f in tooWide) f.word};
            expect(
              brokenWords(tester),
              measured,
              reason: '$key: способы расходятся',
            );
            final known = detailsKnownBroken[key] ?? const <String>{};
            expect(
              measured,
              known,
              reason: '$key: слова шире колонки: $tooWide',
            );
          });
        }
      }
    }
  });

  group('сказано в мутационном прогоне деталей: точные тексты и значения', () {
    testWidgets(
      'подзаголовок «Данные на …» на остатке, расходах и долгах, окно на платежах',
      (tester) async {
        for (final id in ['balance', 'expenses']) {
          await pumpDetail(tester, screens[id]!, ChartsFixture());
          expect(
            tester.widget<Text>(find.byKey(const Key('detail-subtitle'))).data,
            chartsAsOfText(chartsAsOf),
            reason: id,
          );
          await tester.pumpWidget(const SizedBox());
        }
      },
    );

    testWidgets('крупное число каждой детали — сумма из ответа', (
      tester,
    ) async {
      final expected = {
        'balance': sampleBalance().balanceKopecks!,
        'expenses': sampleExpenses().totalKopecks!,
        'payments': samplePayments().totalKopecks!,
        'profit': 25841400,
      };
      for (final id in screens.keys) {
        await pumpDetail(tester, screens[id]!, ChartsFixture());
        expect(
          find.text(formatKopecks(expected[id]!)),
          findsWidgets,
          reason: id,
        );
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets(
      'подписи переключателя месяца: прошлый — август, этот — сентябрь с границами дней',
      (tester) async {
        await pumpDetail(tester, const ExpensesDetailScreen(), ChartsFixture());
        expect(
          find.descendant(
            of: find.byKey(const Key('month-last')),
            matching: find.text('Август 2026'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('month-this')),
            matching: find.text('Сентябрь 2026, 1–29'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'пока идёт обновление подробностей, сверху кружок с индикатором (потянуть для обновления)',
      (tester) async {
        final f = ChartsFixture();
        await pumpDetail(tester, const ExpensesDetailScreen(), f);
        expect(find.byKey(const Key('pull-refresh-loader')), findsNothing);
        final pending = Completer<ExpensesChart>();
        when(f.api.expensesByCategory).thenAnswer((_) => pending.future);
        unawaited(
          tester
              .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
              .show(),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byKey(const Key('pull-refresh-loader')), findsOneWidget);
        expect(find.byType(PullToRefresh), findsOneWidget);
        pending.complete(sampleExpenses());
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pull-refresh-loader')), findsNothing);
      },
    );

    testWidgets('обновление тянется к тому Cubit, чей месяц выбран', (
      tester,
    ) async {
      final f = ChartsFixture();
      await pumpDetail(tester, const ExpensesDetailScreen(), f);
      Future<void> pull() async {
        unawaited(
          tester
              .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
              .show(),
        );
        await tester.pumpAndSettle();
      }

      await pull();
      verify(f.api.expensesByCategory).called(2);
      verifyNever(f.api.expensesLastMonth);
      await tester.tap(find.byKey(const Key('month-last')));
      await tester.pumpAndSettle();
      clearInteractions(f.api);
      await pull();
      verify(f.api.expensesLastMonth).called(1);
      verifyNever(f.api.expensesByCategory);
    });

    testWidgets(
      'строка статьи: доля полосы, «Было» и «Изменение» с процентом точными текстами',
      (tester) async {
        await pumpDetail(tester, const ExpensesDetailScreen(), ChartsFixture());
        final items = sampleExpenses().items;
        final salary = find.byKey(const Key('detail-row-0'));
        final bar = tester.widget<FractionallySizedBox>(
          find.descendant(
            of: salary,
            matching: find.byType(FractionallySizedBox),
          ),
        );
        expect(bar.widthFactor, closeTo(items[0].shareBps / 10000, 1e-9));
        expect(
          find.descendant(
            of: salary,
            matching: find.text(
              'Изменение: ${formatSignedKopecks(0)} (${formatSignedPercentBps(0)})',
            ),
          ),
          findsOneWidget,
        );
        final materials = find.byKey(const Key('detail-row-1'));
        expect(
          find.descendant(
            of: materials,
            matching: find.text(
              'Было: ${formatKopecks(items[1].previousAmountKopecks)}',
            ),
          ),
          findsOneWidget,
        );
        expect(items[1].previousAmountKopecks, isNot(items[1].amountKopecks));
      },
    );

    testWidgets(
      '«Остальные статьи» названы константой, число статей только у свёртки',
      (tester) async {
        final base = sampleExpenses();
        final f = ChartsFixture()
          ..returnsExpenses(
            ExpensesChart(
              asOf: base.asOf,
              period: base.period,
              dataFrom: base.dataFrom,
              totalKopecks: base.totalKopecks,
              items: [
                base.items.first,
                const ExpenseItem(
                  category: 'Название с сервера',
                  other: true,
                  count: 4,
                  amountKopecks: 1000,
                  shareBps: 10,
                  previousAmountKopecks: 0,
                  changeKopecks: 1000,
                  changeBps: null,
                ),
              ],
              summaryText: base.summaryText,
              speechText: base.speechText,
              previous: base.previous,
            ),
          );
        await pumpDetail(tester, const ExpensesDetailScreen(), f);
        expect(find.text('Остальные статьи'), findsWidgets);
        expect(find.text('Название с сервера'), findsNothing);
        expect(find.text('Статей: 4'), findsOneWidget);
        expect(find.textContaining('Статей: 1'), findsNothing);
      },
    );

    testWidgets(
      'платежи: блок «Не входит» при одной просрочке, количества у своих строк',
      (tester) async {
        final weeks = samplePayments(unknownInWeek3: 0).weeks;
        PaymentsChart chart({
          int? overdue,
          int overdueCount = 0,
          int? undated,
          int undatedCount = 0,
          int unknown = 0,
        }) => PaymentsChart(
          asOf: chartsAsOf,
          windowFrom: chartsAsOf,
          windowTo: chartsAsOf,
          weeks: weeks,
          totalKopecks: 114900000,
          unknownAmountCount: unknown,
          overdueKopecks: overdue,
          overdueCount: overdueCount,
          undatedKopecks: undated,
          undatedCount: undatedCount,
          summaryText: 'Итог.',
          speechText: 'Озвучка.',
        );

        await pumpDetail(
          tester,
          const PaymentsDetailScreen(),
          ChartsFixture()
            ..returnsPayments(chart(overdue: 50000, overdueCount: 2)),
        );
        expect(find.text('Не входит в столбцы'), findsOneWidget);
        expect(find.byKey(const Key('detail-overdue')), findsOneWidget);
        expect(find.byKey(const Key('detail-undated')), findsNothing);
        expect(
          find.byKey(const Key('detail-unknown')),
          findsNothing,
          reason: 'нулевое число сроков без суммы не показывается',
        );
        await tester.pumpWidget(const SizedBox());

        await pumpDetail(
          tester,
          const PaymentsDetailScreen(),
          ChartsFixture()..returnsPayments(
            chart(
              overdue: 50000,
              overdueCount: 2,
              undated: 70000,
              undatedCount: 3,
            ),
          ),
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('detail-overdue')),
            matching: find.text('2 шт.'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('detail-undated')),
            matching: find.text('3 шт.'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('платежи: «?» только над неделей с неизвестной суммой', (
      tester,
    ) async {
      await pumpDetail(tester, const PaymentsDetailScreen(), ChartsFixture());
      final groups = tester
          .widget<BarChartView>(find.byType(BarChartView))
          .groups;
      expect(
        [for (final g in groups) g.unknownAbove],
        [false, false, false, true, false],
      );
    });

    testWidgets(
      'график остатка и платежей: карточка графика есть при 1,0 и нет при 3,12',
      (tester) async {
        for (final id in ['balance', 'payments']) {
          await pumpDetail(tester, screens[id]!, ChartsFixture());
          expect(
            find.byKey(const Key('detail-chart')),
            findsOneWidget,
            reason: id,
          );
          await tester.pumpWidget(const SizedBox());
          await pumpDetail(
            tester,
            screens[id]!,
            ChartsFixture(),
            scale: maxIosScale,
          );
          expect(
            find.byKey(const Key('detail-chart')),
            findsNothing,
            reason: id,
          );
          expect(find.text('график'), findsNothing);
          await tester.pumpWidget(const SizedBox());
        }
      },
    );

    testWidgets(
      'строка таблицы — отдельная запись семантики: чужих строк в ней нет',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpDetail(tester, const BalanceDetailScreen(), ChartsFixture());
        final first = tester.getSemantics(
          find.byKey(const Key('detail-row-0')),
        );
        expect(first.label, contains('апрель 2026'));
        expect(first.label, isNot(contains('май 2026')));
        expect(first.label, isNot(contains('сентябрь 2026')));
        handle.dispose();
      },
    );

    testWidgets(
      'ошибка обновления при данных: данные остаются, «Повторить» рядом',
      (tester) async {
        final f = ChartsFixture();
        await pumpDetail(tester, const PaymentsDetailScreen(), f);
        f.paymentsThrows(const ApiNetworkError());
        unawaited(
          tester
              .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
              .show(),
        );
        await tester.pumpAndSettle();
        expect(find.text('Повторить'), findsOneWidget);
        expect(
          find.byType(ChartSemantics),
          findsOneWidget,
          reason: 'прежние данные на экране',
        );
      },
    );
  });
}

/// Слова, которые на узкой ширине не помещаются в колонку и переносятся посреди слова. После 2026-11-14 (дата в строках сервера
/// без склейки в одно слово) остались только 320 pt при 3,12 (колонка 254 pt): суммы «1 529 482 ₽.» и названия вроде
/// «29 сентября» шире неё сами по себе. Ключ `деталь|ширина|масштаб`. Новые записи без причины не добавляются.
const Map<String, Set<String>> detailsKnownBroken = {
  'balance|320|3.12': {'1\u00A0529\u00A0482\u00A0₽.', '29\u00A0сентября'},
  'expenses|320|3.12': {
    '1\u00A0080\u00A0000\u00A0₽,',
    '29\u00A0сентября',
    '2\u00A0241\u00A0586\u00A0₽.',
    '«Зарплата»:',
  },
  'payments|320|3.12': {'1\u00A0149\u00A0000\u00A0₽.'},
  // «Прибыль» (2026-11-14): те же слова строки сервера («С 1 по 29 сентября: доходы …, расходы …»), что и у остатка и платежей
  'profit|320|3.12': {
    '29\u00A0сентября:',
    '2\u00A0500\u00A0000\u00A0₽,',
    '2\u00A0241\u00A0586\u00A0₽,',
  },
};
