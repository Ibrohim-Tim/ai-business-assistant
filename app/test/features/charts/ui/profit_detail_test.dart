import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/format/compact_money.dart';
import 'package:app/core/format/money.dart';
import 'package:app/features/charts/bloc/chart_cubit.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/charts/ui/chart_cards.dart' show ChartBigNumber;
import 'package:app/features/charts/ui/chart_details.dart';
import 'package:app/features/charts/ui/chart_layout.dart';
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:app/features/charts/ui/charts_messages.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../../integration_test/support/chart_checks.dart'
    show chartPointPosition;
import '../../../support/charts_fixture.dart';
import '../../../support/roboto.dart';
import 'chart_details_test.dart' show maxIosScale, pumpDetail;

// Экран «Прибыль» (подробности из «Графиков» и из «Обзора»): линия по месяцам с нулём на оси, выбор точки, таблица значений,
// подпись для чтения вслух. Общие проверки (заголовок, «Назад», слова на 320/360/402, ошибка) идут в chart_details_test.dart по
// всем экранам; здесь то, что относится только к прибыли.

const List<String> keys = [
  '2026-04',
  '2026-05',
  '2026-06',
  '2026-07',
  '2026-08',
  '2026-09',
];
const List<String> labels = ['Апр', 'Май', 'Июн', 'Июл', 'Авг', 'Сен'];

/// Ряд потока с заданной прибылью (доходы 1 000 000 ₽, расходы — разность); `null` — месяц без данных.
CashflowChart flow(List<int?> profits, {bool partialLast = true}) {
  const income = 100000000;
  return CashflowChart(
    asOf: chartsAsOf,
    period: samplePeriod(partial: partialLast),
    dataFrom: null,
    points: [
      for (var i = 0; i < profits.length; i++)
        CashflowPoint(
          key: keys[i],
          label: labels[i],
          partial: partialLast && i == profits.length - 1,
          incomeKopecks: profits[i] == null ? null : income,
          expenseKopecks: profits[i] == null ? null : income - profits[i]!,
          profitKopecks: profits[i],
        ),
    ],
    summaryText: 'Строка сервера про прибыль.',
    speechText: 'Подпись сервера про прибыль.',
  );
}

final Finder screen = find.byType(ProfitDetailScreen);
final Finder info = find.byKey(const Key('chart-info'));
String infoText(WidgetTester tester) => tester
    .widget<Text>(find.descendant(of: info, matching: find.byType(Text)))
    .data!;

void main() {
  setUpAll(() {
    registerFallbackValue(0);
  });
  setUpAll(loadRoboto);

  group('линия с нулём', () {
    testWidgets(
      'ось всегда содержит ноль, даже когда вся прибыль положительная',
      (tester) async {
        final f = ChartsFixture()
          ..returnsCashflow(
            flow([30000000, 41000000, 52000000, 38000000, 45000000, 47000000]),
          );
        await pumpDetail(tester, const ProfitDetailScreen(), f);
        final line = tester.widget<LineChartView>(find.byType(LineChartView));
        expect(line.zeroBased, isTrue);
        final ticks = lineTicks([
          for (final v in [
            30000000,
            41000000,
            52000000,
            38000000,
            45000000,
            47000000,
          ])
            v,
        ], includeZero: true);
        expect(ticks.first, 0);
        expect(axisIsTruncated(ticks), isFalse);
        expect(find.text(axisNotZeroNote), findsNothing);
      },
    );

    testWidgets(
      'отрицательная прибыль: ноль внутри оси, знак «−» в подписях и в таблице',
      (tester) async {
        final values = [
          -40000000,
          -15000000,
          20000000,
          35000000,
          -5000000,
          12000000,
        ];
        final f = ChartsFixture()..returnsCashflow(flow(values));
        await pumpDetail(tester, const ProfitDetailScreen(), f);
        final ticks = lineTicks(values, includeZero: true);
        expect(ticks.first < 0 && ticks.last > 0, isTrue);
        expect(ticks.contains(0), isTrue);
        // таблица: настоящий минус U+2212, не дефис
        final row0 = find.byKey(const Key('detail-row-0'));
        expect(
          find.descendant(
            of: row0,
            matching: find.text(formatKopecks(-40000000)),
          ),
          findsOneWidget,
        );
        expect(formatKopecks(-40000000).codeUnits.first, 0x2212);
        // крупное число: прибыль последнего месяца с данными
        expect(find.text(formatKopecks(12000000)), findsWidgets);
      },
    );

    testWidgets(
      'единица оси под заголовком графика — одна, по размаху данных',
      (tester) async {
        final f = ChartsFixture()
          ..returnsCashflow(
            flow([
              300000000,
              410000000,
              520000000,
              380000000,
              450000000,
              470000000,
            ]),
          );
        await pumpDetail(tester, const ProfitDetailScreen(), f);
        expect(find.text(AxisUnit.millions.label), findsOneWidget);
        expect(find.text(AxisUnit.thousands.label), findsNothing);
      },
    );
  });

  group('выбор точки', () {
    testWidgets('нажатие показывает «Месяц Год: прибыль …», повтор снимает', (
      tester,
    ) async {
      final values = [
        -40000000,
        15000000,
        20000000,
        35000000,
        -5000000,
        12000000,
      ];
      final f = ChartsFixture()..returnsCashflow(flow(values));
      await pumpDetail(tester, const ProfitDetailScreen(), f);
      expect(infoText(tester), chartSelectHint);
      final chart = find.byKey(const Key('detail-chart'));
      await tester.tapAt(chartPointPosition(tester, chart, 0));
      await tester.pump();
      expect(
        infoText(tester),
        monthPointText(
          keys[0],
          'прибыль ${formatKopecks(-40000000)}',
          partial: false,
        ),
      );
      expect(infoText(tester), contains('−'));
      await tester.tapAt(chartPointPosition(tester, chart, 5));
      await tester.pump();
      expect(
        infoText(tester),
        monthPointText(
          keys[5],
          'прибыль ${formatKopecks(12000000)}',
          partial: true,
        ),
      );
      expect(infoText(tester), contains(partialPointNote));
      await tester.tapAt(chartPointPosition(tester, chart, 5));
      await tester.pump();
      expect(infoText(tester), chartSelectHint);
    });

    testWidgets('месяц без данных: «Нет данных», остальные точки выбираются', (
      tester,
    ) async {
      final f = ChartsFixture()
        ..returnsCashflow(
          flow([null, 15000000, 20000000, 35000000, 5000000, 12000000]),
        );
      await pumpDetail(tester, const ProfitDetailScreen(), f);
      final chart = find.byKey(const Key('detail-chart'));
      await tester.tapAt(chartPointPosition(tester, chart, 0));
      await tester.pump();
      expect(
        infoText(tester),
        monthPointText(keys[0], noDataValue, partial: false),
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('detail-row-0')),
          matching: find.text(noDataValue),
        ),
        findsOneWidget,
      );
    });
  });

  group('таблица, подписи и крупный шрифт', () {
    testWidgets('по строке на каждый месяц; неполный месяц с пометкой', (
      tester,
    ) async {
      final f = ChartsFixture()..returnsCashflow(sampleCashflow());
      await pumpDetail(tester, const ProfitDetailScreen(), f);
      final points = sampleCashflow().points;
      for (var i = 0; i < points.length; i++) {
        expect(find.byKey(Key('detail-row-$i')), findsOneWidget);
      }
      expect(find.byKey(Key('detail-row-${points.length}')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(Key('detail-row-${points.length - 1}')),
          matching: find.textContaining(partialSuffix.trim()),
        ),
        findsOneWidget,
      );
    });

    testWidgets('строка сервера и подпись для чтения вслух — как пришли', (
      tester,
    ) async {
      final f = ChartsFixture()
        ..returnsCashflow(
          flow([1, 2, 3, 4, 5, 6].map((v) => v * 1000000).toList()),
        );
      await pumpDetail(tester, const ProfitDetailScreen(), f);
      expect(find.text('Строка сервера про прибыль.'), findsOneWidget);
      final spoken = find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.properties.label == 'Подпись сервера про прибыль.',
      );
      expect(spoken, findsOneWidget);
      expect(find.textContaining(RegExp('[Пп]рогноз')), findsNothing);
    });

    testWidgets('нет данных: текст сервера, без графика и таблицы', (
      tester,
    ) async {
      final f = ChartsFixture()..returnsCashflow(sampleCashflow(empty: true));
      await pumpDetail(tester, const ProfitDetailScreen(), f);
      expect(find.byType(LineChartView), findsNothing);
      expect(find.byKey(const Key('detail-row-0')), findsNothing);
      expect(
        find.text(sampleCashflow(empty: true).summaryText),
        findsOneWidget,
      );
      expect(find.byType(ChartSemantics), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('крупный шрифт: графика и выбора точки нет, таблица остаётся', (
      tester,
    ) async {
      final f = ChartsFixture()..returnsCashflow(sampleCashflow());
      await pumpDetail(
        tester,
        const ProfitDetailScreen(),
        f,
        scale: maxIosScale,
      );
      expect(find.byType(LineChartView), findsNothing);
      expect(info, findsNothing);
      expect(find.byKey(const Key('detail-row-0')), findsOneWidget);
    });
  });

  group('данные и обновление берутся из ряда потока, а не из остатка', () {
    testWidgets('экран прибыли не создаёт и не читает Cubit остатка', (
      tester,
    ) async {
      final f = ChartsFixture()..returnsCashflow(sampleCashflow());
      await pumpDetail(tester, const ProfitDetailScreen(), f);
      verify(() => f.api.cashflow(months: 6)).called(1);
      verifyNever(() => f.api.balance(months: any(named: 'months')));
    });

    testWidgets('«Данные на …» — дата ряда потока', (tester) async {
      final other = CalendarDate(2026, 9, 28);
      final base = sampleCashflow();
      final f = ChartsFixture()
        ..returnsCashflow(
          CashflowChart(
            asOf: other,
            period: base.period,
            dataFrom: base.dataFrom,
            points: base.points,
            summaryText: base.summaryText,
            speechText: base.speechText,
          ),
        );
      await pumpDetail(tester, const ProfitDetailScreen(), f);
      expect(
        tester.widget<Text>(find.byKey(const Key('detail-subtitle'))).data,
        chartsAsOfText(other),
      );
    });

    testWidgets('потянуть вниз обновляет ряд потока', (tester) async {
      final f = ChartsFixture()..returnsCashflow(sampleCashflow());
      await pumpDetail(tester, const ProfitDetailScreen(), f, height: 800);
      await tester.fling(
        find.byType(Scrollable).first,
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();
      verify(() => f.api.cashflow(months: 6)).called(2);
      verifyNever(() => f.api.balance(months: any(named: 'months')));
    });

    testWidgets(
      'смена периода сбрасывает выбор точки даже без мигания загрузки',
      (tester) async {
        final f = ChartsFixture()..returnsCashflow(sampleCashflow());
        await pumpDetail(tester, const ProfitDetailScreen(), f);
        final chart = find.byKey(const Key('detail-chart'));
        await tester.tapAt(chartPointPosition(tester, chart, 2));
        await tester.pump();
        expect(infoText(tester), isNot(chartSelectHint));
        final cubit = tester
            .element(find.byType(ProfitDetailScreen))
            .read<ChartCubit<CashflowChart>>();
        await cubit.setMonths(12);
        await tester.pump();
        expect(infoText(tester), chartSelectHint);
      },
    );
  });

  group('единица оси и крупное число', () {
    testWidgets(
      'ось с нулём меняет единицу: около миллиона рублей это «млн ₽», а не «тыс. ₽»',
      (tester) async {
        // без нуля деления шли бы шагом 2 500 ₽ и подписывались бы в тысячах; с нулём шаг 0,5 млн
        final f = ChartsFixture()
          ..returnsCashflow(
            flow([
              100000000,
              100300000,
              100900000,
              100500000,
              100200000,
              100700000,
            ]),
          );
        await pumpDetail(tester, const ProfitDetailScreen(), f);
        expect(find.text(AxisUnit.millions.label), findsOneWidget);
        expect(find.text(AxisUnit.thousands.label), findsNothing);
      },
    );

    testWidgets(
      'крупное число — прибыль последнего месяца, не доходы и не расходы',
      (tester) async {
        final f = ChartsFixture()
          ..returnsCashflow(
            flow([10000000, 20000000, 30000000, 40000000, 50000000, 60000000]),
          );
        await pumpDetail(tester, const ProfitDetailScreen(), f);
        final big = tester.widget<ChartBigNumber>(find.byType(ChartBigNumber));
        expect(big.text, formatKopecks(60000000));
      },
    );

    testWidgets('в таблице прибыль, а не расходы', (tester) async {
      final f = ChartsFixture()
        ..returnsCashflow(
          flow([10000000, 20000000, 30000000, 40000000, 50000000, 60000000]),
        );
      await pumpDetail(tester, const ProfitDetailScreen(), f);
      final row = find.byKey(const Key('detail-row-1'));
      expect(
        find.descendant(of: row, matching: find.text(formatKopecks(20000000))),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text(formatKopecks(80000000))),
        findsNothing,
        reason: 'расходы месяца',
      );
    });
  });
}
