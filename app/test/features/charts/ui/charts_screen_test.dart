import 'dart:ui' show SemanticsAction;
import 'dart:async';

import 'package:app/app/pull_to_refresh.dart';
import 'package:app/app/skeleton.dart';
import 'package:app/app/skeleton_layouts.dart';
import 'package:app/app/money_loader.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/charts/bloc/chart_cubit.dart';
import 'package:app/features/charts/data/charts_api.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:app/features/charts/ui/charts_messages.dart';
import 'package:app/features/charts/ui/charts_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/charts_fixture.dart';
import '../../../support/charts_json.dart' as cj;
import '../../../support/layout_checks.dart';
import '../../../support/roboto.dart';
import '../../../support/scroll_checks.dart';

// Вкладка «Графики» (макет 1): шесть карточек, независимые состояния, переключатель периода, обновление, подписи сервера как
// есть, график или список по масштабу.

const double maxIosScale = 3.1176;
const String nb = ' ';

Future<void> pumpCharts(
  WidgetTester tester,
  ChartsFixture f, {
  double width = 402,
  double height = 6000,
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
        ],
        child: const ChartsScreen(),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Finder card(String id) => find.byKey(Key('chart-$id'));

/// Заглушка загрузки внутри карточки: узел семантики с подписью «Загрузка».
Finder loadingIn(String id) => find.descendant(
  of: card(id),
  matching: find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.label == 'Загрузка',
  ),
);

const List<String> cardIds = [
  'balance',
  'income-expenses',
  'profit',
  'expenses',
  'receivables',
  'payments',
];
const List<String> cardTitles = [
  'Деньги на счёте',
  'Доходы и расходы по месяцам',
  'Прибыль',
  'Расходы по статьям',
  'Кто должен',
  'Платежи на 30 дней',
];

void main() {
  setUpAll(() {
    registerFallbackValue(0);
  });
  setUpAll(loadRoboto);

  group('содержимое по макету 1', () {
    testWidgets(
      'заголовок, «Данные на …», период 3/6/12 мес и шесть карточек в порядке макета',
      (tester) async {
        await pumpCharts(tester, ChartsFixture());
        expect(find.byKey(const Key('charts-title')), findsOneWidget);
        expect(
          tester.widget<Text>(find.byKey(const Key('charts-title'))).data,
          'Графики',
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('charts-as-of'))).data,
          'Данные на 29$nbсентября${nb}2026',
        );
        for (final label in ['3 мес', '6 мес', '12 мес']) {
          expect(find.text(label), findsOneWidget);
        }
        final tops = [for (final id in cardIds) tester.getTopLeft(card(id)).dy];
        expect(
          tops,
          [...tops]..sort(),
          reason: 'карточки сверху вниз в порядке макета',
        );
        for (var i = 0; i < cardIds.length; i++) {
          expect(
            find.descendant(
              of: card(cardIds[i]),
              matching: find.text(cardTitles[i]),
            ),
            findsOneWidget,
            reason: cardIds[i],
          );
        }
      },
    );

    testWidgets(
      'строки под графиками — summary_text сервера как есть, ничего своего',
      (tester) async {
        final f = ChartsFixture();
        await pumpCharts(tester, f);
        expect(find.text(sampleBalance().summaryText), findsOneWidget);
        // тот же ряд cashflow подписывает «Доходы и расходы» и «Прибыль»
        expect(find.text(sampleCashflow().summaryText), findsNWidgets(2));
        expect(find.text(sampleExpenses().summaryText), findsOneWidget);
        expect(find.text(sampleAging().summaryText), findsOneWidget);
        expect(find.text(samplePayments().summaryText), findsOneWidget);
      },
    );

    testWidgets('крупные числа: остаток и прибыль точной суммой', (
      tester,
    ) async {
      await pumpCharts(tester, ChartsFixture());
      expect(
        find.descendant(
          of: card('balance'),
          matching: find.text('1${nb}529${nb}482$nb₽'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('profit'),
          matching: find.text('258${nb}414$nb₽'),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'легенда «Доходы» и «Расходы», пояснение контура неполного месяца и пунктирного «?»',
      (tester) async {
        await pumpCharts(tester, ChartsFixture());
        expect(
          find.descendant(
            of: card('income-expenses'),
            matching: find.text('Доходы'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: card('income-expenses'),
            matching: find.text('Расходы'),
          ),
          findsOneWidget,
        );
        expect(find.text('Неполный месяц показан контуром.'), findsNWidgets(3));
        expect(
          find.text('Пунктир с вопросом: срок есть, сумма пока неизвестна.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'нет «Пунктир с вопросом», пока нет срока без суммы; нет «Неполный месяц», если месяц целый',
      (tester) async {
        final f = ChartsFixture()
          ..returnsPayments(samplePayments(unknownInWeek3: 0))
          ..returnsBalance(sampleBalance(partialLast: false))
          ..returnsCashflow(sampleCashflow(partialLast: false));
        await pumpCharts(tester, f);
        expect(
          find.text('Пунктир с вопросом: срок есть, сумма пока неизвестна.'),
          findsNothing,
        );
        expect(find.text('Неполный месяц показан контуром.'), findsNothing);
      },
    );

    testWidgets(
      'единицы: «млн ₽, Апр — Сен» у столбцов, «тыс. ₽ по неделям…» у платежей',
      (tester) async {
        await pumpCharts(tester, ChartsFixture());
        expect(find.text('млн$nb₽, Апр — Сен'), findsOneWidget);
        expect(
          find.text('тыс.$nb₽ по неделям, неделя считается с указанной даты'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'статьи расходов: четыре названия и «Остальные статьи» с суммой',
      (tester) async {
        await pumpCharts(tester, ChartsFixture());
        final c = card('expenses');
        for (final name in [
          'Зарплата',
          'Материалы',
          'Аренда',
          'Транспорт и логистика',
        ]) {
          expect(
            find.descendant(of: c, matching: find.text(name)),
            findsOneWidget,
            reason: name,
          );
        }
        expect(
          find.descendant(of: c, matching: find.text('Остальные статьи')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: c, matching: find.text('1${nb}080${nb}000$nb₽')),
          findsOneWidget,
        );
        // налоги (5-я статья, 120 тыс. ₽) собраны вместе с остальными (41 586 ₽): 161 586 ₽
        expect(
          find.descendant(of: c, matching: find.text('Налоги и взносы')),
          findsNothing,
        );
        expect(
          find.descendant(of: c, matching: find.text('161${nb}586$nb₽')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'возраст долгов: названия корзин и суммы, пустые корзины не показаны',
      (tester) async {
        await pumpCharts(tester, ChartsFixture());
        final c = card('receivables');
        for (final name in [
          'Не просрочено',
          'Просрочка до 30 дней',
          'Просрочка от 31 до 60 дней',
          'Просрочка больше 60 дней',
        ]) {
          expect(
            find.descendant(of: c, matching: find.text(name)),
            findsOneWidget,
            reason: name,
          );
        }
        expect(
          find.descendant(of: c, matching: find.text('Срок не указан')),
          findsNothing,
        );
        expect(
          find.descendant(of: c, matching: find.text('Возраст не определён')),
          findsNothing,
        );
        expect(
          find.descendant(of: c, matching: find.text('880${nb}000$nb₽')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: c, matching: find.text('640${nb}000$nb₽')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'переход в деталь есть у остатка, расходов, долгов, платежей и прибыли (шеврон у заголовка) и нет у доходов с расходами',
      (tester) async {
        await pumpCharts(tester, ChartsFixture());
        for (final id in [
          'balance',
          'expenses',
          'receivables',
          'payments',
          'profit',
        ]) {
          await tester.scrollUntilVisible(
            find.byKey(Key('detail-open-$id')),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          final open = find.byKey(Key('detail-open-$id'));
          expect(
            find.descendant(
              of: card(id),
              matching: find.byIcon(Icons.chevron_right_rounded),
            ),
            findsOneWidget,
            reason: 'шеврон в карточке «$id»',
          );
          expect(
            tester.getSize(open).height >= 48,
            isTrue,
            reason: 'область нажатия «$id»',
          );
        }
        for (final id in ['income-expenses']) {
          expect(find.byKey(Key('detail-open-$id')), findsNothing);
          expect(
            find.descendant(
              of: card(id),
              matching: find.byIcon(Icons.chevron_right_rounded),
            ),
            findsNothing,
            reason: 'у «$id» перехода нет',
          );
          expect(
            find.descendant(of: card(id), matching: find.byType(InkWell)),
            findsNothing,
          );
        }
      },
    );

    testWidgets('у остатка над графиком подписана единица оси, как у прибыли', (
      tester,
    ) async {
      await pumpCharts(tester, ChartsFixture());
      for (final (id, unit) in [
        ('balance', 'млн\u00A0₽'),
        ('profit', 'тыс.\u00A0₽'),
      ]) {
        await tester.scrollUntilVisible(
          card(id),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.descendant(of: card(id), matching: find.text(unit)),
          findsOneWidget,
          reason: id,
        );
      }
    });

    testWidgets(
      'строка перехода: заголовок, кнопка, подсказка «Открыть подробности», нажатие',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpCharts(tester, ChartsFixture());
        final node = tester.getSemantics(
          find.byKey(const Key('detail-open-balance')),
        );
        final data = node.getSemanticsData();
        expect(data.label, 'Деньги на счёте');
        expect(data.hint, 'Открыть подробности');
        expect(data.flagsCollection.isButton, isTrue);
        expect(data.flagsCollection.isHeader, isTrue);
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        handle.dispose();
      },
    );

    testWidgets(
      '«Данные на …» берётся самой поздней из дат загруженных карточек и не показывается, пока ничего не пришло',
      (tester) async {
        final gate = Completer<BalanceChart>();
        final f = ChartsFixture();
        when(() => f.api.balance(months: any(named: 'months')))
            .thenAnswer((_) => gate.future);
        when(f.api.expensesByCategory)
            .thenAnswer((_) => Completer<ExpensesChart>().future);
        when(f.api.receivablesAging)
            .thenAnswer((_) => Completer<AgingChart>().future);
        when(f.api.payments30d)
            .thenAnswer((_) => Completer<PaymentsChart>().future);
        when(() => f.api.cashflow(months: any(named: 'months')))
            .thenAnswer((_) => Completer<CashflowChart>().future);
        await pumpCharts(tester, f, settle: false);
        expect(find.byKey(const Key('charts-as-of')), findsNothing);
        gate.complete(sampleBalance());
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('charts-as-of')), findsOneWidget);
      },
    );
  });

  group('прокрутка', () {
    testWidgets(
      'iOS (с отскоком): данные загружены, листаем вниз до конца и назад — ни заглушки, ни индикатора, ни новых запросов',
      (tester) async {
        await onIos(() async {
          final f = ChartsFixture();
          await pumpCharts(tester, f, height: 600);
          await scrollDownAndBackWithoutLoading(tester, apis: [f.api]);
        });
      },
    );
  });

  group('состояния карточек независимы', () {
    testWidgets(
      'загрузка: у каждой карточки заглушка «Загрузка», заголовки на месте, данных нет',
      (tester) async {
        final handle = tester.ensureSemantics();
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
        for (var i = 0; i < cardIds.length; i++) {
          expect(
            find.descendant(
              of: card(cardIds[i]),
              matching: find.text(cardTitles[i]),
            ),
            findsOneWidget,
          );
          expect(loadingIn(cardIds[i]), findsOneWidget, reason: cardIds[i]);
        }
        expect(find.byType(RefreshIndicator), findsOneWidget);
        handle.dispose();
      },
    );

    for (final failing in [
      'balance',
      'cashflow',
      'expenses',
      'aging',
      'payments',
    ]) {
      testWidgets(
        'ошибка только у запроса $failing: остальные карточки с данными',
        (tester) async {
          final f = ChartsFixture();
          switch (failing) {
            case 'balance':
              f.balanceThrows(const ApiNetworkError());
            case 'cashflow':
              f.cashflowThrows(const ApiNetworkError());
            case 'expenses':
              f.expensesThrows(const ApiNetworkError());
            case 'aging':
              f.agingThrows(const ApiNetworkError());
            default:
              f.paymentsThrows(const ApiNetworkError());
          }
          await pumpCharts(tester, f);
          final bad = switch (failing) {
            'balance' => ['balance'],
            'cashflow' => ['income-expenses', 'profit'],
            'expenses' => ['expenses'],
            'aging' => ['receivables'],
            _ => ['payments'],
          };
          for (final id in cardIds) {
            final retry = find.descendant(
              of: card(id),
              matching: find.text('Повторить'),
            );
            expect(
              retry,
              bad.contains(id) ? findsOneWidget : findsNothing,
              reason: id,
            );
          }
          expect(
            find.text('Нет связи с сервером. Проверьте интернет и повторите.'),
            findsNWidgets(bad.length),
          );
        },
      );
    }

    testWidgets('«Повторить» перезапрашивает только свою карточку', (
      tester,
    ) async {
      final f = ChartsFixture()..agingThrows(const ApiServerError(500));
      await pumpCharts(tester, f);
      clearInteractions(f.api);
      f.returnsAging(sampleAging());
      await tester.tap(
        find.descendant(
          of: card('receivables'),
          matching: find.text('Повторить'),
        ),
      );
      await tester.pumpAndSettle();
      verify(f.api.receivablesAging).called(1);
      verifyNever(() => f.api.balance(months: any(named: 'months')));
      verifyNever(() => f.api.cashflow(months: any(named: 'months')));
      verifyNever(f.api.expensesByCategory);
      verifyNever(f.api.payments30d);
      expect(
        find.descendant(
          of: card('receivables'),
          matching: find.text('Повторить'),
        ),
        findsNothing,
      );
      expect(find.text(sampleAging().summaryText), findsOneWidget);
    });

    testWidgets('текст ошибки сервера на карточке не показывается', (
      tester,
    ) async {
      final f = ChartsFixture()..balanceThrows(const ApiRejected(418));
      await pumpCharts(tester, f);
      expect(find.textContaining('418'), findsNothing);
      expect(find.textContaining('teapot'), findsNothing);
    });

    testWidgets(
      'нет данных (пустые ряды): вместо графика только текст сервера',
      (tester) async {
        final f = ChartsFixture()
          ..returnsCashflow(sampleCashflow(empty: true))
          ..returnsExpenses(sampleExpenses(empty: true))
          ..returnsAging(sampleAging(empty: true))
          ..returnsPayments(samplePayments(empty: true));
        await pumpCharts(tester, f);
        expect(find.text('За эти месяцы данных ещё нет.'), findsNWidgets(2));
        expect(
          find.text('С 1 по 29$nbсентября расходов не было.'),
          findsOneWidget,
        );
        expect(find.text('Долгов клиентов перед вами нет.'), findsOneWidget);
        expect(
          find.text(
            'Известных платежей на 30 дней по 29$nbоктября 2026$nbгода нет.',
          ),
          findsOneWidget,
        );
        expect(find.byType(BarChartView), findsNothing);
        expect(find.byType(SegmentedBar), findsNothing);
      },
    );

    testWidgets('остаток без данных: текст сервера и никакого «0 ₽»', (
      tester,
    ) async {
      final f = ChartsFixture()
        ..returnsBalance(
          const BalanceChart(
            asOf: null,
            period: null,
            balanceKopecks: null,
            dataFrom: null,
            points: [],
            summaryText: 'Данных ещё нет, синхронизация не прошла.',
            speechText: 'Данных ещё нет, синхронизация не прошла.',
          ),
        );
      await pumpCharts(tester, f);
      expect(
        find.text('Данных ещё нет, синхронизация не прошла.'),
        findsOneWidget,
      );
      // «0 ₽» не выдумывается: суммы остатка в карточке нет
      expect(
        find.descendant(
          of: card('balance'),
          matching: find.textContaining('₽'),
        ),
        findsNothing,
      );
      expect(
        find.byType(LineChartView),
        findsWidgets,
        reason: 'линия прибыли других карточек остаётся',
      );
    });

    testWidgets(
      'после закрытия доступа карточки ничего не рисуют и не показывают ошибку',
      (tester) async {
        final f = ChartsFixture()..allThrow(const ApiSubscriptionInactive());
        await pumpCharts(tester, f);
        expect(find.text('Повторить'), findsNothing);
        expect(find.textContaining('Что-то пошло не так'), findsNothing);
        for (final t in cardTitles) {
          expect(find.text(t), findsNothing, reason: t);
        }
      },
    );
  });

  group('обновление и период', () {
    testWidgets(
      'пока идёт обновление, сверху кружок с индикатором (потянуть для обновления), с ответом он исчезает',
      (tester) async {
        final f = ChartsFixture();
        await pumpCharts(tester, f, height: 800);
        expect(find.byKey(const Key('pull-refresh-loader')), findsNothing);
        final pending = Completer<ExpensesChart>();
        when(f.api.expensesByCategory).thenAnswer((_) => pending.future);
        await tester.fling(
          find.byType(Scrollable).first,
          const Offset(0, 400),
          1000,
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

    testWidgets('потянуть вниз — обновляются все пять запросов', (
      tester,
    ) async {
      final f = ChartsFixture();
      await pumpCharts(tester, f, height: 800);
      clearInteractions(f.api);
      await tester.fling(
        find.byType(Scrollable).first,
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();
      verify(() => f.api.balance(months: 6)).called(1);
      verify(() => f.api.cashflow(months: 6)).called(1);
      verify(f.api.expensesByCategory).called(1);
      verify(f.api.receivablesAging).called(1);
      verify(f.api.payments30d).called(1);
    });

    testWidgets('сначала шесть месяцев: каждый запрос один раз при открытии', (
      tester,
    ) async {
      final f = ChartsFixture();
      await pumpCharts(tester, f);
      verify(() => f.api.balance(months: 6)).called(1);
      verify(() => f.api.cashflow(months: 6)).called(1);
      verify(f.api.expensesByCategory).called(1);
      verify(f.api.receivablesAging).called(1);
      verify(f.api.payments30d).called(1);
    });

    testWidgets(
      '«12 мес»: остаток и поток запрашиваются за 12, статьи, долги и платежи не трогаются',
      (tester) async {
        final f = ChartsFixture();
        await pumpCharts(tester, f);
        clearInteractions(f.api);
        await tester.tap(find.byKey(const Key('period-12')));
        await tester.pumpAndSettle();
        verify(() => f.api.balance(months: 12)).called(1);
        verify(() => f.api.cashflow(months: 12)).called(1);
        verifyNever(f.api.expensesByCategory);
        verifyNever(f.api.receivablesAging);
        verifyNever(f.api.payments30d);
      },
    );

    testWidgets(
      '«3 мес» после «12 мес»; повторное нажатие на выбранный период запросов не даёт',
      (tester) async {
        final f = ChartsFixture();
        await pumpCharts(tester, f);
        await tester.tap(find.byKey(const Key('period-12')));
        await tester.pumpAndSettle();
        clearInteractions(f.api);
        await tester.tap(find.byKey(const Key('period-12')));
        await tester.pumpAndSettle();
        verifyNever(() => f.api.balance(months: any(named: 'months')));
        await tester.tap(find.byKey(const Key('period-3')));
        await tester.pumpAndSettle();
        verify(() => f.api.balance(months: 3)).called(1);
        verify(() => f.api.cashflow(months: 3)).called(1);
      },
    );

    testWidgets(
      'выбранный период — залитая кнопка и «выбрано» в семантике; остальные — с рамкой',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpCharts(tester, ChartsFixture());
        expect(
          find.byKey(const Key('period-6')).evaluate().single.widget,
          isA<FilledButton>(),
        );
        expect(
          find.byKey(const Key('period-3')).evaluate().single.widget,
          isA<OutlinedButton>(),
        );
        expect(
          find.byKey(const Key('period-12')).evaluate().single.widget,
          isA<OutlinedButton>(),
        );
        expect(
          tester.getSemantics(find.byKey(const Key('period-6'))),
          matchesSemantics(
            label: '6 мес',
            isButton: true,
            isSelected: true,
            isEnabled: true,
            hasEnabledState: true,
            hasSelectedState: true,
            hasTapAction: true,
            isFocusable: true,
            hasFocusAction: true,
          ),
        );
        expect(
          tester.getSemantics(find.byKey(const Key('period-3'))),
          matchesSemantics(
            label: '3 мес',
            isButton: true,
            isEnabled: true,
            hasEnabledState: true,
            hasSelectedState: true,
            hasTapAction: true,
            isFocusable: true,
            hasFocusAction: true,
          ),
        );
        await tester.tap(find.byKey(const Key('period-12')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('period-12')).evaluate().single.widget,
          isA<FilledButton>(),
        );
        expect(
          find.byKey(const Key('period-6')).evaluate().single.widget,
          isA<OutlinedButton>(),
        );
        handle.dispose();
      },
    );

    testWidgets(
      'при смене периода старые данные остаются только в статьях, долгах и платежах',
      (tester) async {
        final handle = tester.ensureSemantics();
        final gate = Completer<BalanceChart>();
        final f = ChartsFixture();
        await pumpCharts(tester, f);
        when(() => f.api.balance(months: 12)).thenAnswer((_) => gate.future);
        await tester.tap(find.byKey(const Key('period-12')));
        await tester.pump();
        expect(
          find.descendant(
            of: card('balance'),
            matching: find.text('1${nb}529${nb}482$nb₽'),
          ),
          findsNothing,
        );
        expect(loadingIn('balance'), findsOneWidget);
        expect(find.text(sampleExpenses().summaryText), findsOneWidget);
        gate.complete(sampleBalance());
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: card('balance'),
            matching: find.text('1${nb}529${nb}482$nb₽'),
          ),
          findsOneWidget,
        );
        handle.dispose();
      },
    );
  });

  group('шапка, заглушки загрузки, ошибка поверх данных, период', () {
    testWidgets(
      'ошибка обновления поверх показанных данных: данные остаются, рядом «Повторить»',
      (tester) async {
        final f = ChartsFixture();
        await pumpCharts(tester, f, height: 800);
        f.balanceThrows(const ApiNetworkError());
        await tester.fling(
          find.byType(Scrollable).first,
          const Offset(0, 400),
          1000,
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: card('balance'),
            matching: find.text('Повторить'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: card('balance'),
            matching: find.text(sampleBalance().summaryText),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'заглушка по форме содержимого: серые блоки с полосой вместо индикатора, высота карточки близка к настоящей (страница не прыгает)',
      (tester) async {
        await pumpCharts(tester, ChartsFixture());
        final real = {
          for (final id in cardIds) id: tester.getSize(card(id)).height,
        };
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
        await pumpCharts(tester, f, settle: false);
        expect(find.byType(MoneyLoader), findsNothing);
        for (final id in cardIds) {
          final skeleton = find.descendant(
            of: card(id),
            matching: find.byType(ChartCardSkeleton),
          );
          expect(skeleton, findsOneWidget, reason: id);
          final height = tester.getSize(card(id)).height;
          expect(
            (height - real[id]!).abs(),
            lessThanOrEqualTo(real[id]! * 0.05 + 8),
            reason: '$id: с заглушкой $height, с данными ${real[id]}',
          );
          // область графика (если она есть) с радиусом 12, как у прежних заглушек
          final areas = find.descendant(
            of: skeleton,
            matching: find.byWidgetPredicate(
              (w) => w is SkeletonBar && !w.scaled,
            ),
          );
          for (final e in areas.evaluate()) {
            expect((e.widget as SkeletonBar).radius, 12, reason: id);
          }
        }
      },
    );

    testWidgets(
      '«Данные на» нет, пока данных нет: загрузка и ошибки всех карточек',
      (tester) async {
        final loading = ChartsFixture();
        when(() => loading.api.balance(months: any(named: 'months')))
            .thenAnswer((_) => Completer<BalanceChart>().future);
        when(() => loading.api.cashflow(months: any(named: 'months')))
            .thenAnswer((_) => Completer<CashflowChart>().future);
        when(loading.api.expensesByCategory)
            .thenAnswer((_) => Completer<ExpensesChart>().future);
        when(loading.api.receivablesAging)
            .thenAnswer((_) => Completer<AgingChart>().future);
        when(loading.api.payments30d)
            .thenAnswer((_) => Completer<PaymentsChart>().future);
        await pumpCharts(tester, loading, settle: false);
        expect(find.byKey(const Key('charts-title')), findsOneWidget);
        expect(find.byKey(const Key('charts-as-of')), findsNothing);
        final failing = ChartsFixture()
          ..balanceThrows(const ApiNetworkError())
          ..cashflowThrows(const ApiNetworkError())
          ..expensesThrows(const ApiNetworkError())
          ..agingThrows(const ApiNetworkError())
          ..paymentsThrows(const ApiNetworkError());
        await pumpCharts(tester, failing);
        expect(find.byKey(const Key('charts-as-of')), findsNothing);
      },
    );

    testWidgets(
      '«Данные на» — самая поздняя дата среди карточек (месяц важнее дня)',
      (tester) async {
        final f = ChartsFixture()
          ..returnsCashflow(
            CashflowChart.fromJson({
              ...cj.cashflowJson(),
              'as_of': '2026-10-02',
            }),
          )
          ..returnsExpenses(
            ExpensesChart.fromJson({
              ...cj.expensesJson(),
              'as_of': '2026-09-30',
            }),
          );
        await pumpCharts(tester, f);
        expect(
          tester.widget<Text>(find.byKey(const Key('charts-as-of'))).data,
          chartsAsOfText(CalendarDate(2026, 10, 2)),
        );
      },
    );

    testWidgets(
      'статьи пилота (длинные названия новых категорий и «Остальные статьи») при 1,0, 2,0 и максимуме: названия и суммы на месте, без переполнения',
      (tester) async {
        Map<String, Object?> it(
          String name,
          int amount, {
          bool other = false,
          int count = 1,
        }) => {
          'category': name,
          'other': other,
          'count': count,
          'amount_kopecks': amount,
          'share_bps': 1000,
          'previous_amount_kopecks': amount,
          'change_kopecks': 0,
          'change_bps': 0,
        };
        final chart = ExpensesChart.fromJson({
          ...cj.expensesJson(),
          'items': [
            it('Закупка товара', 4500000000),
            it('Коммунальные услуги', 610000000),
            it('Профессиональные услуги', 500000000),
            it('Банк и эквайринг', 400000000),
            it('Требует проверки', 300000000),
            it('Зарплата', 200000000),
            it('Остальные статьи', 100000000, other: true, count: 7),
          ],
        });
        for (final scale in [1.0, 2.0, maxIosScale]) {
          final f = ChartsFixture()..returnsExpenses(chart);
          await pumpCharts(tester, f, scale: scale);
          final c = card('expenses');
          // карточка показывает четыре крупные статьи, остальные (пятая и дальше) собраны в «Остальные статьи»: 3 + 2 + 1 млн ₽
          for (final name in [
            'Закупка товара',
            'Коммунальные услуги',
            'Профессиональные услуги',
            'Банк и эквайринг',
            'Остальные статьи',
          ]) {
            expect(
              find.descendant(of: c, matching: find.text(name)),
              findsOneWidget,
              reason: '$name при масштабе $scale',
            );
          }
          expect(
            find.descendant(of: c, matching: find.text('Требует проверки')),
            findsNothing,
          );
          expect(
            find.descendant(
              of: c,
              matching: find.text('6${nb}000${nb}000$nb₽'),
            ),
            findsOneWidget,
            reason: 'свёрнутые статьи при масштабе $scale',
          );
          expect(
            tester.takeException(),
            isNull,
            reason: 'переполнение при масштабе $scale',
          );
          await tester.pumpWidget(const SizedBox());
        }
      },
    );

    testWidgets('кнопки периода: видимая кнопка не ниже 48 pt при 1,0 и 2,0', (
      tester,
    ) async {
      for (final scale in [1.0, 2.0]) {
        await pumpCharts(tester, ChartsFixture(), scale: scale);
        for (final months in chartMonthChoices) {
          final material = find.descendant(
            of: find.byKey(Key('period-$months')),
            matching: find.byType(Material),
          );
          expect(
            tester.getSize(material.first).height,
            greaterThanOrEqualTo(48),
            reason: '$months мес при $scale',
          );
        }
      }
    });

    testWidgets('экран открывается с периодом, уже выбранным в Cubit', (
      tester,
    ) async {
      final f = ChartsFixture();
      tester.view.physicalSize = const Size(402, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: MultiBlocProvider(
            providers: [
              BlocProvider(
                create: (_) => ChartCubit<BalanceChart>(
                  loader: (m) => f.api.balance(months: m),
                  months: 12,
                )..load(),
              ),
              BlocProvider(
                create: (_) => ChartCubit<CashflowChart>(
                  loader: (m) => f.api.cashflow(months: m),
                  months: 12,
                )..load(),
              ),
              BlocProvider(
                create: (_) => ChartCubit<ExpensesChart>(
                  loader: (_) => f.api.expensesByCategory(),
                )..load(),
              ),
              BlocProvider(
                create: (_) => ChartCubit<AgingChart>(
                  loader: (_) => f.api.receivablesAging(),
                )..load(),
              ),
              BlocProvider(
                create: (_) => ChartCubit<PaymentsChart>(
                  loader: (_) => f.api.payments30d(),
                )..load(),
              ),
            ],
            child: const ChartsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('period-12')).evaluate().single.widget,
        isA<FilledButton>(),
      );
      expect(
        find.byKey(const Key('period-6')).evaluate().single.widget,
        isA<OutlinedButton>(),
      );
      verify(() => f.api.balance(months: 12)).called(1);
    });
  });

  group('график или список по масштабу шрифта', () {
    testWidgets('1,0: линии и столбцы нарисованы, списка значений нет', (
      tester,
    ) async {
      await pumpCharts(tester, ChartsFixture());
      expect(find.byType(LineChartView), findsNWidgets(2));
      expect(find.byType(BarChartView), findsNWidgets(2));
      expect(find.byType(ValueRows), findsNothing);
    });

    testWidgets('2,0 на 402: график остаётся (подписи осей прорежены)', (
      tester,
    ) async {
      await pumpCharts(tester, ChartsFixture(), scale: 2.0);
      expect(find.byType(LineChartView), findsNWidgets(2));
      expect(find.byType(ValueRows), findsNothing);
    });

    testWidgets(
      '3,12: вместо графиков списки значений (остаток, доходы и расходы, прибыль, платежи)',
      (tester) async {
        await pumpCharts(
          tester,
          ChartsFixture(),
          scale: maxIosScale,
          height: 20000,
        );
        expect(find.byType(LineChartView), findsNothing);
        expect(find.byType(BarChartView), findsNothing);
        expect(find.byType(ValueRows), findsNWidgets(4));
        // остаток по месяцам списком
        final c = card('balance');
        expect(
          find.descendant(of: c, matching: find.text('апрель 2026')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: c, matching: find.text('2${nb}400${nb}000$nb₽')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: c,
            matching: find.text('сентябрь 2026 (неполный)'),
          ),
          findsOneWidget,
        );
        // доходы и расходы
        expect(
          find.descendant(
            of: card('income-expenses'),
            matching: find.text('Доходы: 2${nb}500${nb}000$nb₽'),
          ),
          findsWidgets,
        );
        // платежи: неделя и срок без суммы
        expect(
          find.descendant(
            of: card('payments'),
            matching: find.text('Есть срок без известной суммы.'),
          ),
          findsOneWidget,
        );
        // единицы и пояснение контура относятся к графику и в списке не показываются
        expect(find.text('Неполный месяц показан контуром.'), findsNothing);
        expect(find.textContaining('млн'), findsNothing);
      },
    );

    testWidgets(
      '3,12: статьи и долги остаются полосами и легендой (это не график осей)',
      (tester) async {
        await pumpCharts(
          tester,
          ChartsFixture(),
          scale: maxIosScale,
          height: 20000,
        );
        expect(find.byType(SegmentedBar), findsNWidgets(2));
      },
    );

    testWidgets(
      'узкая колонка 320 при 2,0: график или список — но без исключений',
      (tester) async {
        await pumpCharts(
          tester,
          ChartsFixture(),
          width: 320,
          scale: 2.0,
          height: 12000,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('одна точка в ряду остатка — список (линии нет)', (
      tester,
    ) async {
      final f = ChartsFixture()
        ..returnsBalance(sampleBalance(values: [152948200]));
      await pumpCharts(tester, f);
      expect(
        find.descendant(of: card('balance'), matching: find.byType(ValueRows)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('balance'),
          matching: find.byType(LineChartView),
        ),
        findsNothing,
      );
    });

    testWidgets('месяцы до первого снимка в списке: «Нет данных», а не 0 ₽', (
      tester,
    ) async {
      final f = ChartsFixture()
        ..returnsBalance(
          sampleBalance(values: [null, null, 100000, 110000, 120000, 130000]),
        );
      await pumpCharts(tester, f, scale: maxIosScale, height: 20000);
      expect(
        find.descendant(of: card('balance'), matching: find.text('Нет данных')),
        findsNWidgets(2),
      );
    });
  });

  group('раскладка: ширины 320, 360, 402 × масштабы 1,0 / 2,0 / 3,12', () {
    for (final width in [320.0, 360.0, 402.0]) {
      for (final scale in [1.0, 2.0, maxIosScale]) {
        testWidgets(
          '${width.toInt()} pt, масштаб $scale: без исключений, ничего не обрезано и не вылезает за край',
          (tester) async {
            await pumpCharts(
              tester,
              ChartsFixture(),
              width: width,
              scale: scale,
              height: 30000,
            );
            expect(tester.takeException(), isNull);
            expectNothingClipped(tester, width);
            // карточки не выходят за поля экрана
            for (final id in cardIds) {
              final r = tester.getRect(card(id));
              expect(r.left, greaterThanOrEqualTo(15.5), reason: id);
              expect(r.right, lessThanOrEqualTo(width - 15.5), reason: id);
            }
          },
        );

        testWidgets(
          '${width.toInt()} pt, масштаб $scale: ошибки всех карточек тоже помещаются',
          (tester) async {
            await pumpCharts(
              tester,
              ChartsFixture()..allThrow(const ApiNetworkError()),
              width: width,
              scale: scale,
              height: 30000,
            );
            expect(tester.takeException(), isNull);
            expectNothingClipped(tester, width);
          },
        );
      }
    }

    testWidgets(
      'кнопки периода переносятся на следующую строку, не вылезая за экран',
      (tester) async {
        await pumpCharts(
          tester,
          ChartsFixture(),
          width: 320,
          scale: maxIosScale,
          height: 30000,
        );
        for (final m in [3, 6, 12]) {
          final r = tester.getRect(find.byKey(Key('period-$m')));
          expect(r.right, lessThanOrEqualTo(320 - 16 + 0.5));
          expect(r.height, greaterThanOrEqualTo(48));
        }
      },
    );
  });
}
