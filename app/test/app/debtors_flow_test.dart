import 'package:app/app/shell.dart';
import 'package:app/features/charts/bloc/chart_cubit.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/charts/ui/charts_messages.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../support/charts_fixture.dart';
import '../support/overview_fixture.dart';
import '../support/roboto.dart';
import 'shell_test.dart' show maxIosScale, openTab, pumpShell;

// Строки-корзины на экране «Кто должен» ведут в списки должников: /charts/receivables/<корзина> и /home/receivables/<корзина>.
// Свой Cubit на каждое открытие (один запрос), «назад» возвращает туда, откуда пришли («‹ Кто должен»), допустимы только шесть
// известных корзин.

const filled = ['current', 'overdue_1_30', 'overdue_31_60', 'overdue_60_plus'];

GoRouter routerOf(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first));
String location(WidgetTester tester) => routerOf(tester).state.matchedLocation;
final Finder detailTitle = find.byKey(const Key('detail-title'));
final Finder detailBack = find.byKey(const Key('detail-back'));
final Finder chevron = find.byIcon(Icons.chevron_right_rounded);
Finder bucketRow(int i) => find.byKey(Key('detail-row-$i'));

/// Нажимает строку: список ленивый, строка может быть ниже построенной части, поэтому её сначала показывают.
Future<void> tapRow(WidgetTester tester, int i) async {
  if (bucketRow(i).evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      bucketRow(i),
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await Scrollable.ensureVisible(
    tester.element(bucketRow(i)),
    alignment: 0.3,
    duration: Duration.zero,
  );
  await tester.pumpAndSettle();
  await tester.tap(bucketRow(i));
  await tester.pumpAndSettle();
}

Future<void> openReceivables(WidgetTester tester) async {
  await openTab(tester, 'Графики');
  await tester.scrollUntilVisible(
    find.byKey(const Key('detail-open-receivables')),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await Scrollable.ensureVisible(
    tester.element(find.byKey(const Key('detail-open-receivables'))),
    alignment: 0.2,
    duration: Duration.zero,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('detail-open-receivables')));
  await tester.pumpAndSettle();
  expect(location(tester), '/charts/receivables');
}

void main() {
  setUpAll(() {
    registerFallbackValue(0);
    registerFallbackValue('');
  });
  setUpAll(loadRoboto);

  group('строка корзины: шеврон, область, подсказка', () {
    testWidgets(
      'непустые корзины с шевроном и подсказкой «Открыть список», область не меньше 48',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpShell(tester, charts: ChartsFixture());
        await openReceivables(tester);
        expect(chevron, findsNWidgets(filled.length));
        for (var i = 0; i < filled.length; i++) {
          expect(bucketRow(i), findsOneWidget);
          expect(
            find.descendant(of: bucketRow(i), matching: chevron),
            findsOneWidget,
          );
          expect(
            tester
                .getSize(
                  find.descendant(
                    of: bucketRow(i),
                    matching: find.byType(InkWell),
                  ),
                )
                .height,
            greaterThanOrEqualTo(48),
          );
          final data = tester.getSemantics(bucketRow(i)).getSemanticsData();
          expect(data.flagsCollection.isButton, isTrue, reason: filled[i]);
          expect(data.hint, openListHint);
          expect(data.label, contains(agingBucketLabel(filled[i])));
        }
        handle.dispose();
      },
    );

    testWidgets(
      'пустые корзины («без срока», «неизвестно») строки не имеют, шеврона нет',
      (tester) async {
        await pumpShell(tester, charts: ChartsFixture());
        await openReceivables(tester);
        expect(find.text(agingBucketLabel('no_due_date')), findsNothing);
        expect(find.text(agingBucketLabel('unknown')), findsNothing);
      },
    );

    testWidgets(
      'корзина с нулевой суммой или без долгов, а также неизвестный ключ: строка без шеврона и без нажатия',
      (tester) async {
        final charts = ChartsFixture()
          ..returnsAging(
            AgingChart(
              asOf: chartsAsOf,
              totalKopecks: 300,
              buckets: const [
                AgingBucket(
                  key: 'current',
                  amountKopecks: 100,
                  count: 0,
                ), // сумма есть, долгов нет
                AgingBucket(key: 'overdue_1_30', amountKopecks: 100, count: 1),
                AgingBucket(
                  key: 'mystery',
                  amountKopecks: 100,
                  count: 1,
                ), // ключа нет среди шести
                AgingBucket(
                  key: 'overdue_60_plus',
                  amountKopecks: 0,
                  count: 2,
                ), // долги есть, суммы нет
              ],
              overdueKopecks: 100,
              summaryText: 'Вам должны 3 ₽.',
              speechText: 'Кто должен.',
            ),
          );
        await pumpShell(tester, charts: charts);
        await openReceivables(tester);
        // строки по порядку: current, overdue_1_30, mystery (overdue_60_plus с нулём не показывается)
        expect(
          find.descendant(of: bucketRow(0), matching: chevron),
          findsNothing,
          reason: 'сумма есть, долгов нет',
        );
        expect(
          find.descendant(of: bucketRow(0), matching: find.byType(InkWell)),
          findsNothing,
        );
        expect(
          find.descendant(of: bucketRow(1), matching: chevron),
          findsOneWidget,
          reason: 'обычная корзина',
        );
        expect(
          find.descendant(of: bucketRow(2), matching: chevron),
          findsNothing,
          reason: 'ключ вне шести',
        );
        await tapRow(tester, 0);
        expect(location(tester), '/charts/receivables');
        verifyNever(() => charts.api.receivablesDebtors(any()));
      },
    );
  });

  group('с вкладки «Графики»', () {
    for (var i = 0; i < filled.length; i++) {
      testWidgets(
        '«${filled[i]}»: /charts/receivables/${filled[i]}, один запрос, назад «‹ Кто должен», затем на вкладку',
        (tester) async {
          final charts = ChartsFixture();
          await pumpShell(tester, charts: charts);
          await openReceivables(tester);
          verifyNever(() => charts.api.receivablesDebtors(any()));
          clearInteractions(charts.api);

          await tapRow(tester, i);
          expect(location(tester), '/charts/receivables/${filled[i]}');
          expect(
            tester.widget<Text>(detailTitle).data,
            agingBucketLabel(filled[i]),
          );
          expect(find.byType(AppNavBar), findsNothing);
          verify(() => charts.api.receivablesDebtors(filled[i])).called(1);
          verifyNoMoreInteractions(charts.api);
          expect(
            find.text(sampleDebtors(filled[i]).items.first.name),
            findsWidgets,
          );

          // подпись возврата — «Кто должен», не «Графики»
          expect(
            find.descendant(
              of: detailBack,
              matching: find.text(receivablesCardTitle),
            ),
            findsOneWidget,
          );
          await tester.tap(detailBack);
          await tester.pumpAndSettle();
          expect(location(tester), '/charts/receivables');
          expect(tester.widget<Text>(detailTitle).data, receivablesCardTitle);
          expect(
            find.byType(AppNavBar),
            findsNothing,
            reason: 'подробности дебиторки, панель скрыта',
          );
          expect(
            find.descendant(of: detailBack, matching: find.text(chartsTitle)),
            findsOneWidget,
          );
          verifyNoMoreInteractions(charts.api);

          await tester.tap(detailBack);
          await tester.pumpAndSettle();
          expect(location(tester), '/charts');
          expect(find.byType(AppNavBar), findsOneWidget);
        },
      );
    }

    testWidgets(
      'каждое открытие — новый Cubit и новый запрос; закрытая страница Cubit закрывает',
      (tester) async {
        final charts = ChartsFixture();
        await pumpShell(tester, charts: charts);
        await openReceivables(tester);
        await tapRow(tester, 0);
        final first = tester
            .element(detailTitle)
            .read<ChartCubit<DebtorsChart>>();
        await tester.tap(detailBack);
        await tester.pumpAndSettle();
        expect(first.isClosed, isTrue);
        await tapRow(tester, 0);
        final second = tester
            .element(detailTitle)
            .read<ChartCubit<DebtorsChart>>();
        expect(identical(first, second), isFalse);
        verify(() => charts.api.receivablesDebtors('current')).called(2);
        await tester.tap(detailBack);
        await tester.pumpAndSettle();
        await tapRow(tester, 1);
        verify(() => charts.api.receivablesDebtors('overdue_1_30')).called(1);
      },
    );

    testWidgets(
      'жест «назад» системы возвращает на «Кто должен», а не на вкладку',
      (tester) async {
        await pumpShell(tester, charts: ChartsFixture());
        await openReceivables(tester);
        await tapRow(tester, 1);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(location(tester), '/charts/receivables');
      },
    );

    testWidgets(
      'прямой путь на список: «назад» ведёт на «Кто должен», потом на вкладку',
      (tester) async {
        await pumpShell(tester, charts: ChartsFixture());
        routerOf(tester).go('/charts/receivables/overdue_31_60');
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(detailTitle).data,
          agingBucketLabel('overdue_31_60'),
        );
        await tester.tap(detailBack);
        await tester.pumpAndSettle();
        expect(location(tester), '/charts/receivables');
      },
    );

    testWidgets('прокрутка «Кто должен» сохраняется после возврата из списка', (
      tester,
    ) async {
      await pumpShell(
        tester,
        charts: ChartsFixture(),
        size: const Size(402, 380),
      );
      await openReceivables(tester);
      ScrollPosition position() =>
          tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      position().jumpTo(position().maxScrollExtent);
      await tester.pumpAndSettle();
      final before = position().pixels;
      expect(before, greaterThan(0));
      await tester.tap(bucketRow(filled.length - 1), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(location(tester), startsWith('/charts/receivables/'));
      await tester.tap(detailBack);
      await tester.pumpAndSettle();
      expect(position().pixels, before);
    });
  });

  group('с «Обзора» (карточка по правилу receivable_overdue)', () {
    OverviewFixture overview() => OverviewFixture(
      insight: card(
        status: InsightStatus.flag,
        variant: InsightVariant.alert,
        main: 'Дебитор не платит.',
        rule: InsightRule.receivableOverdue,
      ),
    );

    testWidgets(
      '/home/receivables/<корзина>: назад на «Кто должен» (подпись «‹ Кто должен»), затем на «Обзор»',
      (tester) async {
        final charts = ChartsFixture();
        await pumpShell(tester, overview: overview(), charts: charts);
        await tester.tap(find.byKey(const Key('insight-card')));
        await tester.pumpAndSettle();
        expect(location(tester), '/home/receivables');
        expect(
          find.descendant(of: detailBack, matching: find.text('Обзор')),
          findsOneWidget,
        );
        await tapRow(tester, 2);
        expect(location(tester), '/home/receivables/overdue_31_60');
        verify(() => charts.api.receivablesDebtors('overdue_31_60')).called(1);
        expect(find.byType(AppNavBar), findsNothing);
        expect(
          find.descendant(
            of: detailBack,
            matching: find.text(receivablesCardTitle),
          ),
          findsOneWidget,
        );
        await tester.tap(detailBack);
        await tester.pumpAndSettle();
        expect(location(tester), '/home/receivables');
        expect(
          find.descendant(of: detailBack, matching: find.text('Обзор')),
          findsOneWidget,
        );
        await tester.tap(detailBack);
        await tester.pumpAndSettle();
        expect(location(tester), '/home');
        expect(find.byType(AppNavBar), findsOneWidget);
      },
    );

    testWidgets(
      'прямой путь /home/receivables/current: «назад» ведёт на /home/receivables',
      (tester) async {
        await pumpShell(tester, charts: ChartsFixture());
        routerOf(tester).go('/home/receivables/current');
        await tester.pumpAndSettle();
        await tester.tap(detailBack);
        await tester.pumpAndSettle();
        expect(location(tester), '/home/receivables');
      },
    );
  });

  group('допустимые пути', () {
    testWidgets('неизвестная корзина и лишние хвосты уводят на «Обзор»', (
      tester,
    ) async {
      await pumpShell(tester, charts: ChartsFixture());
      for (final bad in [
        '/charts/receivables/overdue',
        '/charts/receivables/CURRENT',
        '/charts/receivables/current/x',
        '/home/receivables/nonsense',
        '/charts/balance/current',
        '/home/payments/current',
      ]) {
        routerOf(tester).go(bad);
        await tester.pumpAndSettle();
        expect(location(tester), '/home', reason: bad);
        expect(find.byType(AppNavBar), findsOneWidget);
      }
    });

    testWidgets('на всех двенадцати путях списков панель вкладок скрыта', (
      tester,
    ) async {
      await pumpShell(tester, charts: ChartsFixture());
      for (final prefix in ['/charts/receivables', '/home/receivables']) {
        for (final key in agingBucketKeys) {
          routerOf(tester).go('$prefix/$key');
          await tester.pumpAndSettle();
          expect(location(tester), '$prefix/$key');
          expect(find.byType(AppNavBar), findsNothing, reason: '$prefix/$key');
          expect(detailTitle, findsOneWidget);
        }
      }
    });
  });

  group('для чтения с экрана и крупный шрифт', () {
    testWidgets(
      'подпись возврата «Назад к «Кто должен»» на списке, «Назад к графикам» на дебиторке',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpShell(tester, charts: ChartsFixture());
        await openReceivables(tester);
        expect(find.bySemanticsLabel(backToChartsLabel), findsOneWidget);
        await tapRow(tester, 0);
        expect(find.bySemanticsLabel(backToReceivablesLabel), findsOneWidget);
        expect(find.bySemanticsLabel(backToChartsLabel), findsNothing);
        handle.dispose();
      },
    );

    testWidgets(
      'максимум шрифта: список открывается, имя целиком, ничего не вылезает',
      (tester) async {
        await pumpShell(
          tester,
          charts: ChartsFixture(),
          textScale: maxIosScale,
        );
        await openReceivables(tester);
        await tapRow(tester, 3);
        expect(location(tester), '/charts/receivables/overdue_60_plus');
        expect(find.text('ООО «СтройАльянс»'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
