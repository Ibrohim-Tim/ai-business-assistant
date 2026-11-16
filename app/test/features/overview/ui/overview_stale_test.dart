import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/format/money.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/clock_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/overview_fixture.dart';
import '../../../support/roboto.dart';
import 'overview_screen_test.dart' show pumpScreen;

// Плашка «Данные могли устареть» на «Обзоре»: на месте строки «Данные на …», та же граница, что на «Сроках».

String staleOf(String day) =>
    'Данные на $day\u00A0сентября 2026. Они могли устареть: проверьте, что учёт в 1\u0421 обновлён.';
Finder get notice => find.byKey(const Key('stale-notice'));
Finder get freshness => find.byKey(const Key('freshness'));

void main() {
  setUpAll(loadRoboto);

  group('общая дата (карточка и баланс на 29 сентября)', () {
    for (final (days, shown) in [
      (1, false),
      (2, false),
      (3, false),
      (4, true),
      (40, true),
    ]) {
      testWidgets(
        'через $days сут.: ${shown ? "плашка вместо строки свежести" : "строка свежести, плашки нет"}',
        (tester) async {
          await pumpScreen(
            tester,
            OverviewFixture(),
            clock: clockDaysAfterFixtureData(days),
          );
          if (shown) {
            expect(notice, findsOneWidget);
            expect(find.text(staleOf('29')), findsOneWidget);
            expect(
              freshness,
              findsNothing,
              reason: 'второго «Данные на …» рядом нет',
            );
            expect(find.textContaining('Данные на'), findsOneWidget);
          } else {
            expect(notice, findsNothing);
            expect(freshness, findsOneWidget);
          }
          // сами данные на месте в обоих случаях
          expect(find.text(sampleMain), findsOneWidget);
          expect(find.text(formatKopecks(150012345)), findsOneWidget);
        },
      );
    }

    testWidgets('дата данных в будущем: плашки нет, строка свежести остаётся', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        OverviewFixture(),
        clock: clockDaysAfterFixtureData(-5),
      );
      expect(notice, findsNothing);
      expect(freshness, findsOneWidget);
    });

    testWidgets(
      'граница суток по Москве: 23:59:59 — свежие, 00:00:00 — устарели',
      (tester) async {
        await pumpScreen(
          tester,
          OverviewFixture(),
          clock: AppClock(() => DateTime.utc(2026, 10, 2, 20, 59, 59)),
        );
        expect(notice, findsNothing);
        await pumpScreen(
          tester,
          OverviewFixture(),
          clock: AppClock(() => DateTime.utc(2026, 10, 2, 21, 0, 0)),
        );
        expect(notice, findsOneWidget);
      },
    );

    testWidgets(
      'плашка стоит под заголовком и над карточкой «Главное сегодня»',
      (tester) async {
        await pumpScreen(
          tester,
          OverviewFixture(),
          clock: clockDaysAfterFixtureData(10),
        );
        expect(
          tester.getTopLeft(notice).dy,
          greaterThan(
            tester.getBottomLeft(find.byKey(const Key('overview-title'))).dy -
                1,
          ),
        );
        expect(
          tester.getBottomLeft(notice).dy,
          lessThan(tester.getTopLeft(find.byKey(const Key('insight-card'))).dy),
        );
      },
    );
  });

  group('разные даты: у каждой секции своя подпись', () {
    testWidgets(
      'старая устарела, новая свежая: плашка у старой, обычная подпись у новой',
      (tester) async {
        // баланс на 28 сентября, карточка на 29-е; сегодня 2 октября: 28-е — 4 суток (устарело), 29-е — 3 (свежее)
        final f = OverviewFixture(balanceValue: balance(asOf: sampleDayBefore));
        await pumpScreen(tester, f, clock: clockDaysAfterFixtureData(3));
        expect(notice, findsOneWidget);
        expect(find.text(staleOf('28')), findsOneWidget);
        expect(
          find.text('Данные на 29\u00A0сентября\u00A02026'),
          findsOneWidget,
        );
        expect(freshness, findsNothing);
      },
    );

    testWidgets('обе устарели: две плашки, каждая со своей датой', (
      tester,
    ) async {
      final f = OverviewFixture(balanceValue: balance(asOf: sampleDayBefore));
      await pumpScreen(tester, f, clock: clockDaysAfterFixtureData(10));
      expect(notice, findsNWidgets(2));
      expect(find.text(staleOf('29')), findsOneWidget);
      expect(find.text(staleOf('28')), findsOneWidget);
    });

    testWidgets('обе свежие: плашек нет', (tester) async {
      final f = OverviewFixture(balanceValue: balance(asOf: sampleDayBefore));
      await pumpScreen(tester, f, clock: clockDaysAfterFixtureData(1));
      expect(notice, findsNothing);
    });
  });

  group('особые случаи', () {
    testWidgets(
      'данных ещё нет совсем (ни карточка, ни остаток не имеют даты): плашки нет и ошибки тоже',
      (tester) async {
        final f = OverviewFixture(
          insight: card(
            status: InsightStatus.noData,
            variant: InsightVariant.info,
          ),
          balanceValue: const BalanceSummary.noData(),
        );
        await pumpScreen(tester, f, clock: clockDaysAfterFixtureData(400));
        expect(notice, findsNothing);
        expect(freshness, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'у карточки даты нет, у остатка есть и старая: плашка только у остатка',
      (tester) async {
        final f = OverviewFixture(
          insight: card(
            status: InsightStatus.noData,
            variant: InsightVariant.info,
          ),
        );
        await pumpScreen(tester, f, clock: clockDaysAfterFixtureData(10));
        expect(notice, findsOneWidget);
      },
    );

    testWidgets('ошибка загрузки, данных нет: плашки нет', (tester) async {
      final f = OverviewFixture()
        ..insightThrows(const ApiNetworkError())
        ..balanceThrows(const ApiNetworkError());
      await pumpScreen(tester, f, clock: clockDaysAfterFixtureData(100));
      expect(notice, findsNothing);
    });

    testWidgets('обновление: данные стали свежими — плашка исчезает', (
      tester,
    ) async {
      final f = OverviewFixture();
      final s = await pumpScreen(
        tester,
        f,
        clock: clockDaysAfterFixtureData(10),
      );
      expect(notice, findsOneWidget);
      f.insightReturns(card(asOf: CalendarDate(2026, 10, 8)));
      f.balanceReturns(balance(asOf: CalendarDate(2026, 10, 8)));
      await s.cubit.refresh();
      await tester.pumpAndSettle();
      expect(notice, findsNothing);
      expect(freshness, findsOneWidget);
    });

    testWidgets('обновить не удалось: прежние данные и плашка остаются', (
      tester,
    ) async {
      final f = OverviewFixture();
      final s = await pumpScreen(
        tester,
        f,
        clock: clockDaysAfterFixtureData(10),
      );
      f
        ..insightThrows(const ApiNetworkError())
        ..balanceThrows(const ApiNetworkError());
      await s.cubit.refresh();
      await tester.pumpAndSettle();
      expect(notice, findsOneWidget);
      expect(find.text(sampleMain), findsOneWidget);
    });
  });

  group('раскладка (360 и 402, масштабы 1,0 / 2,0 / 3,12)', () {
    for (final width in [360.0, 402.0]) {
      for (final scale in [1.0, 2.0, 3.1176]) {
        testWidgets('ширина $width, масштаб $scale', (tester) async {
          await pumpScreen(
            tester,
            OverviewFixture(),
            size: Size(width, 3500),
            textScale: scale,
            clock: clockDaysAfterFixtureData(10),
          );
          expect(tester.takeException(), isNull);
          expect(notice, findsOneWidget);
          expectNothingClipped(tester, width);
          expectParagraphFits(staleOf('29'));
        });
      }
    }
  });
}
