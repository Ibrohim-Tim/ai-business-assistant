import 'package:app/app/theme.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/charts/ui/chart_details.dart'
    show BalanceDetailScreen;
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:app/features/charts/ui/charts_messages.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/charts_fixture.dart';
import '../../../support/roboto.dart';
import '../../../support/wcag.dart';
import '../../../support/word_checks.dart';
import 'chart_details_test.dart' show maxIosScale, pumpDetail;
import 'charts_screen_test.dart' show card, pumpCharts;

// Пометка «Шкала не с нуля» у единицы оси: видна только у усечённой оси, читается с экрана, не рвёт слова, контраст не ниже 4,5:1.
// Чистая функция «усечена ли ось» и её границы — test/core/format/compact_money_test.dart и chart_layout_test.dart.

Finder noteIn(Finder scope) =>
    find.descendant(of: scope, matching: find.text(axisNotZeroNote));

/// Остаток с делениями от нуля: ряд поднимается от нуля, нижнее деление 0, ось не усечена.
BalanceChart fromZero() => sampleBalance(
  values: [0, 50000000, 100000000, 80000000, 120000000, 152948200],
);

/// Остаток целиком в минусе: все деления ниже нуля, ось усечена.
BalanceChart allNegative() => sampleBalance(
  values: [
    -240000000,
    -210000000,
    -190000000,
    -170000000,
    -150000000,
    -152948200,
  ],
  balance: -152948200,
);

void main() {
  setUpAll(loadRoboto);

  group('главная карточка «Деньги на счёте»', () {
    testWidgets(
      'усечённая ось (образец 1,5–2,4 млн ₽): пометка рядом с единицей, одна',
      (tester) async {
        await pumpCharts(tester, ChartsFixture());
        expect(noteIn(card('balance')), findsOneWidget);
        expect(
          find.descendant(of: card('balance'), matching: find.text('млн ₽')),
          findsOneWidget,
        );
      },
    );

    testWidgets('ось от нуля: пометки нет', (tester) async {
      await pumpCharts(tester, ChartsFixture()..returnsBalance(fromZero()));
      expect(noteIn(card('balance')), findsNothing);
    });

    testWidgets('весь остаток ниже нуля: ось усечена, пометка есть', (
      tester,
    ) async {
      await pumpCharts(tester, ChartsFixture()..returnsBalance(allNegative()));
      expect(noteIn(card('balance')), findsOneWidget);
    });

    testWidgets(
      'список вместо графика (3,12): оси нет, пометки нет ни на экране, ни в подписи',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpCharts(
          tester,
          ChartsFixture(),
          scale: maxIosScale,
          height: 20000,
        );
        expect(noteIn(card('balance')), findsNothing);
        expect(find.bySemanticsLabel(RegExp(axisNotZeroNote)), findsNothing);
        handle.dispose();
      },
    );

    testWidgets(
      'пометка читается с экрана: дописана в подпись карточки, видимая копия исключена',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpCharts(tester, ChartsFixture());
        final spoken = '${sampleBalance().speechText} $axisNotZeroNote.';
        expect(find.bySemanticsLabel(spoken), findsOneWidget);
        expect(
          tester
              .widget<ChartSemantics>(
                find.descendant(
                  of: card('balance'),
                  matching: find.byType(ChartSemantics),
                ),
              )
              .spoken,
          spoken,
        );
        // видимая пометка отдельно не читается (внутри подписи карточки всё исключено)
        expect(find.bySemanticsLabel(axisNotZeroNote), findsNothing);
        handle.dispose();
      },
    );

    testWidgets('ось от нуля: подпись карточки без пометки', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpCharts(tester, ChartsFixture()..returnsBalance(fromZero()));
      expect(find.bySemanticsLabel(fromZero().speechText), findsOneWidget);
      handle.dispose();
    });
  });

  group('«Прибыль»: ось всегда с нуля, пометки нет', () {
    CashflowChart profit(List<int> values) {
      final base = sampleCashflow();
      return CashflowChart(
        asOf: base.asOf,
        period: base.period,
        dataFrom: base.dataFrom,
        points: [
          for (var i = 0; i < values.length; i++)
            CashflowPoint(
              key: base.points[i].key,
              label: base.points[i].label,
              partial: false,
              incomeKopecks: 300000000,
              expenseKopecks: 300000000 - values[i],
              profitKopecks: values[i],
            ),
        ],
        summaryText: base.summaryText,
        speechText: base.speechText,
      );
    }

    for (final (name, values) in [
      (
        'положительная',
        [40000000, 35000000, 30000000, 28000000, 26000000, 25841400],
      ),
      (
        'отрицательная',
        [-4000000, -3500000, -3000000, -2800000, -2600000, -2584140],
      ),
      ('нулевая', [0, 0, 0, 0, 0, 0]),
      ('через ноль', [-4000000, -1000000, 0, 2000000, 3000000, 4000000]),
    ]) {
      testWidgets('$name прибыль', (tester) async {
        await pumpCharts(
          tester,
          ChartsFixture()..returnsCashflow(profit(values)),
        );
        expect(noteIn(card('profit')), findsNothing);
        final line = tester.widget<LineChartView>(
          find.descendant(
            of: card('profit'),
            matching: find.byType(LineChartView),
          ),
        );
        expect(line.zeroBased, isTrue);
      });
    }
  });

  group('деталь «Деньги на счёте»', () {
    testWidgets('пометка есть у усечённой оси и нет у оси от нуля', (
      tester,
    ) async {
      await pumpDetail(tester, const BalanceDetailScreen(), ChartsFixture());
      expect(find.text(axisNotZeroNote), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pumpDetail(
        tester,
        const BalanceDetailScreen(),
        ChartsFixture()..returnsBalance(fromZero()),
      );
      expect(find.text(axisNotZeroNote), findsNothing);
    });

    testWidgets(
      'в детали пометка — обычный читаемый текст (вне подписи карточки)',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpDetail(tester, const BalanceDetailScreen(), ChartsFixture());
        expect(find.bySemanticsLabel(RegExp(axisNotZeroNote)), findsOneWidget);
        handle.dispose();
      },
    );

    testWidgets('крупный шрифт: графика нет, пометки нет', (tester) async {
      await pumpDetail(
        tester,
        const BalanceDetailScreen(),
        ChartsFixture(),
        scale: maxIosScale,
      );
      expect(find.text(axisNotZeroNote), findsNothing);
    });
  });

  group('контраст и слова', () {
    test('цвет пометки к белой карточке не ниже 4,5:1 (расчётом)', () {
      final color = buildAppTheme().subtitle.color!;
      expect(wcagContrast(color, AppColors.card), greaterThanOrEqualTo(4.5));
    });

    for (final width in [320.0, 360.0, 402.0]) {
      for (final scale in [1.0, 2.0, maxIosScale]) {
        testWidgets(
          'слова пометки не рвутся: ${width.toInt()} pt, масштаб $scale',
          (tester) async {
            // на 3,12 вместо графика список, пометки нет: проверяется только то, что она есть и не рвётся там, где показана
            await pumpCharts(
              tester,
              ChartsFixture(),
              width: width,
              scale: scale,
              height: 30000,
            );
            final noteWords = axisNotZeroNote.split(' ').toSet();
            expect(
              {for (final f in wordsThatDoNotFit(tester)) f.word}
                  .intersection(noteWords),
              isEmpty,
            );
            expect(
              noteIn(card('balance')),
              scale == maxIosScale ? findsNothing : findsOneWidget,
            );
            await tester.pumpWidget(const SizedBox());
            await pumpDetail(
              tester,
              const BalanceDetailScreen(),
              ChartsFixture(),
              width: width,
              scale: scale,
            );
            expect(
              {for (final f in wordsThatDoNotFit(tester)) f.word}
                  .intersection(noteWords),
              isEmpty,
            );
          },
        );
      }
    }
  });
}
