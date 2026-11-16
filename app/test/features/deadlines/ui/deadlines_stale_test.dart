import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:app/features/deadlines/data/deadlines_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/clock_fixture.dart';
import '../../../support/deadlines_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/roboto.dart';
import 'deadlines_screen_test.dart' show pumpDeadlines;

// Плашка «Данные могли устареть» на «Сроках»: порог, особые случаи, обновление. Фикстура: дата данных 29 сентября 2026.

const String staleText =
    'Данные на 29\u00A0сентября 2026. Они могли устареть: проверьте, что учёт в 1\u0421 обновлён.';
Finder get notice => find.byKey(const Key('stale-notice'));

void main() {
  setUpAll(loadRoboto);

  group('порог в сутках от даты данных (29 сентября)', () {
    for (final (days, shown) in [
      (0, false),
      (2, false),
      (3, false),
      (4, true),
      (40, true),
    ]) {
      testWidgets('через $days сут.: плашка ${shown ? "есть" : "нет"}', (
        tester,
      ) async {
        await pumpDeadlines(
          tester,
          DeadlinesFixture(),
          clock: clockDaysAfterFixtureData(days),
        );
        expect(notice, shown ? findsOneWidget : findsNothing);
        expect(find.text(staleText), shown ? findsOneWidget : findsNothing);
      });
    }

    testWidgets('дата данных в будущем: плашки нет', (tester) async {
      await pumpDeadlines(
        tester,
        DeadlinesFixture(),
        clock: clockDaysAfterFixtureData(-10),
      );
      expect(notice, findsNothing);
    });

    testWidgets(
      'граница суток по Москве: 23:59:59 — свежие, 00:00:00 — устарели',
      (tester) async {
        await pumpDeadlines(
          tester,
          DeadlinesFixture(),
          clock: AppClock(() => DateTime.utc(2026, 10, 2, 20, 59, 59)),
        );
        expect(notice, findsNothing);
        await pumpDeadlines(
          tester,
          DeadlinesFixture(),
          clock: AppClock(() => DateTime.utc(2026, 10, 2, 21, 0, 0)),
        );
        expect(notice, findsOneWidget);
      },
    );
  });

  group('особые случаи', () {
    testWidgets(
      'даты данных нет (синхронизации ещё не было): плашки нет, ошибки тоже',
      (tester) async {
        final f = DeadlinesFixture(
          report: DeadlinesReport(
            asOf: null,
            items: [
              DeadlineItem(
                title: 'Платежи контрагентам',
                dueDate: deadline().dueDate,
                amountKopecks: null,
                daysUntilDue: null,
                isNearest: false,
              ),
            ],
          ),
        );
        await pumpDeadlines(tester, f, clock: clockDaysAfterFixtureData(400));
        expect(notice, findsNothing);
        expect(tester.takeException(), isNull);
        expect(find.text('Платежи контрагентам'), findsOneWidget);
      },
    );

    testWidgets(
      'список пуст, дата известна и старая: плашка есть, сообщение «сроков нет» тоже',
      (tester) async {
        final f = DeadlinesFixture(
          report: DeadlinesReport(asOf: deadlinesAsOf, items: const []),
        );
        await pumpDeadlines(tester, f, clock: clockDaysAfterFixtureData(10));
        expect(notice, findsOneWidget);
        expect(find.textContaining('Данные на'), findsOneWidget);
      },
    );

    testWidgets('плашка стоит над списком срок, ниже заголовка', (
      tester,
    ) async {
      await pumpDeadlines(
        tester,
        DeadlinesFixture(),
        clock: clockDaysAfterFixtureData(10),
      );
      final firstCard = find.byKey(
        Key('deadline-${deadline().dueDate}-${deadline().title}'),
      );
      expect(firstCard, findsOneWidget);
      expect(
        tester.getBottomLeft(notice).dy,
        lessThan(tester.getTopLeft(firstCard).dy),
      );
      expect(
        tester.getTopLeft(notice).dy,
        greaterThan(tester.getBottomLeft(find.text('Сроки')).dy - 1),
      );
    });

    testWidgets('загрузка (ответа ещё нет): плашки нет', (tester) async {
      final f = DeadlinesFixture();
      await pumpDeadlines(
        tester,
        f,
        load: false,
        clock: clockDaysAfterFixtureData(10),
      );
      expect(notice, findsNothing);
    });

    testWidgets('ошибка без прежних данных: плашки нет', (tester) async {
      final f = DeadlinesFixture()..throws(const ApiNetworkError());
      await pumpDeadlines(tester, f, clock: clockDaysAfterFixtureData(10));
      expect(notice, findsNothing);
    });
  });

  group('обновление', () {
    testWidgets('устаревшие данные обновились на свежие: плашка исчезает', (
      tester,
    ) async {
      final f = DeadlinesFixture();
      final s = await pumpDeadlines(
        tester,
        f,
        clock: clockDaysAfterFixtureData(10),
      );
      expect(notice, findsOneWidget);
      f.returns(
        DeadlinesReport(
          asOf: CalendarDate(2026, 10, 8),
          items: [deadline(nearest: true)],
        ),
      );
      await s.cubit.refresh();
      await tester.pumpAndSettle();
      expect(notice, findsNothing);
    });

    testWidgets(
      'свежие данные обновились на устаревшие: плашка появляется с новой датой',
      (tester) async {
        final f = DeadlinesFixture(
          report: DeadlinesReport(
            asOf: CalendarDate(2026, 10, 8),
            items: [deadline(nearest: true)],
          ),
        );
        final s = await pumpDeadlines(
          tester,
          f,
          clock: clockDaysAfterFixtureData(10),
        );
        expect(notice, findsNothing);
        f.returns(sampleDeadlines());
        await s.cubit.refresh();
        await tester.pumpAndSettle();
        expect(find.text(staleText), findsOneWidget);
      },
    );

    testWidgets(
      'обновить не удалось: прежние данные и плашка остаются, рядом пометка ошибки',
      (tester) async {
        final f = DeadlinesFixture();
        final s = await pumpDeadlines(
          tester,
          f,
          clock: clockDaysAfterFixtureData(10),
        );
        expect(notice, findsOneWidget);
        f.throws(const ApiNetworkError());
        await s.cubit.refresh();
        await tester.pumpAndSettle();
        expect(notice, findsOneWidget);
        expect(find.text(staleText), findsOneWidget);
        expect(find.text('Повторить'), findsOneWidget);
      },
    );

    testWidgets('пока идёт обновление, плашка не пропадает', (tester) async {
      final f = DeadlinesFixture();
      final s = await pumpDeadlines(
        tester,
        f,
        clock: clockDaysAfterFixtureData(10),
      );
      final pending = s.cubit.refresh();
      await tester.pump();
      expect(notice, findsOneWidget);
      await pending;
      await tester.pumpAndSettle();
      expect(notice, findsOneWidget);
    });
  });

  group('раскладка (360 и 402, масштабы 1,0 / 2,0 / 3,12)', () {
    for (final width in [360.0, 402.0]) {
      for (final scale in [1.0, 2.0, 3.1176]) {
        testWidgets('ширина $width, масштаб $scale', (tester) async {
          await pumpDeadlines(
            tester,
            DeadlinesFixture(),
            size: Size(width, 3000),
            textScale: scale,
            clock: clockDaysAfterFixtureData(10),
          );
          expect(tester.takeException(), isNull);
          expect(notice, findsOneWidget);
          expectNothingClipped(tester, width);
          expectParagraphFits(staleText);
        });
      }
    }
  });
}
