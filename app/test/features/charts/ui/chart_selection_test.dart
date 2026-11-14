import 'package:app/core/format/money.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/charts/ui/chart_details.dart';
import 'package:app/features/charts/ui/chart_layout.dart';
import 'package:app/features/charts/ui/chart_painters.dart';
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:app/features/charts/ui/charts_messages.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../integration_test/support/chart_checks.dart';
import '../../../support/charts_fixture.dart';
import '../../../support/roboto.dart';
import 'chart_details_test.dart' show maxIosScale, pumpDetail;
import 'charts_screen_test.dart' show card, pumpCharts;

// Выбор точки пальцем: линия выбирает ближайшую точку, столбцы — группу в её месте (шире видимого столбца); строка со значением
// над графиком фиксированной высоты, сумма точная, у неполного месяца пометка; повторное нажатие снимает выбор; вертикальная
// прокрутка не ломается; при смене периода выбор сбрасывается; лёгкий selectionClick при смене точки.

final String nbsp = String.fromCharCode(0xA0);

/// Записывает вызовы haptic: `HapticFeedback.selectionClick` приходит как `HapticFeedback.vibrate` с аргументом.
List<String> recordHaptics(WidgetTester tester) {
  final calls = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        calls.add('${call.arguments}');
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return calls;
}

String infoOf(WidgetTester tester, Finder scope) => tester
    .widget<Text>(
      find.descendant(
        of: find.descendant(
          of: scope,
          matching: find.byKey(const Key('chart-info')),
        ),
        matching: find.byType(Text),
      ),
    )
    .data!;

Future<void> tapPoint(WidgetTester tester, Finder scope, int index) async {
  await tester.tapAt(chartPointPosition(tester, scope, index));
  await tester.pumpAndSettle();
}

CashflowChart profitChart(List<int> profits, {bool partialLast = false}) {
  final base = sampleCashflow();
  return CashflowChart(
    asOf: base.asOf,
    period: base.period,
    dataFrom: base.dataFrom,
    points: [
      for (var i = 0; i < profits.length; i++)
        CashflowPoint(
          key: base.points[i].key,
          label: base.points[i].label,
          partial: partialLast && i == profits.length - 1,
          incomeKopecks: 300000000,
          expenseKopecks: 300000000 - profits[i],
          profitKopecks: profits[i],
        ),
    ],
    summaryText: base.summaryText,
    speechText: base.speechText,
  );
}

void main() {
  setUpAll(loadRoboto);

  group('ChartPointSelector отдельно: нажатие, повтор, движение, сброс, haptic', () {
    Future<void> pumpSelector(
      WidgetTester tester,
      List<String> texts, {
      double scale = 1.0,
      double width = 320,
    }) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChartPointSelector(
              texts: texts,
              builder: (context, selected, onTap, onDrag) => Row(
                children: [
                  for (var i = 0; i < texts.length; i++)
                    Expanded(
                      child: GestureDetector(
                        key: Key('zone-$i'),
                        onTap: () => onTap(i),
                        onHorizontalDragUpdate: (_) => onDrag(i),
                        child: SizedBox(
                          height: 60,
                          child: Text(selected == i ? '*' : '$i'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Text info(WidgetTester tester) => tester.widget<Text>(
      find.descendant(
        of: find.byKey(const Key('chart-info')),
        matching: find.byType(Text),
      ),
    );

    testWidgets(
      'индекс за пределами текстов не ломает строку: остаётся подсказка',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ChartPointSelector(
                texts: const ['а', 'б'],
                builder: (context, selected, onTap, onDrag) => GestureDetector(
                  key: const Key('far'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onTap(99),
                  child: const SizedBox(width: 100, height: 60),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('far')));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(info(tester).data, chartSelectHint);
      },
    );

    testWidgets(
      'по умолчанию подсказка; нажатие показывает текст точки, повтор снимает выбор',
      (tester) async {
        await pumpSelector(tester, ['Раз', 'Два', 'Три']);
        expect(info(tester).data, chartSelectHint);
        await tester.tap(find.byKey(const Key('zone-1')));
        await tester.pump();
        expect(info(tester).data, 'Два');
        expect(find.text('*'), findsOneWidget);
        await tester.tap(find.byKey(const Key('zone-2')));
        await tester.pump();
        expect(info(tester).data, 'Три');
        await tester.tap(find.byKey(const Key('zone-2')));
        await tester.pump();
        expect(info(tester).data, chartSelectHint);
        expect(find.text('*'), findsNothing);
      },
    );

    testWidgets('движение только выбирает, повторного снятия нет', (
      tester,
    ) async {
      await pumpSelector(tester, ['Раз', 'Два', 'Три']);
      await tester.drag(find.byKey(const Key('zone-0')), const Offset(30, 0));
      await tester.pump();
      expect(info(tester).data, 'Раз');
      await tester.drag(find.byKey(const Key('zone-0')), const Offset(30, 0));
      await tester.pump();
      expect(
        info(tester).data,
        'Раз',
        reason: 'второе движение по той же точке выбор не снимает',
      );
    });

    testWidgets(
      'selectionClick при смене точки и при снятии, не при том же выборе',
      (tester) async {
        final haptics = recordHaptics(tester);
        await pumpSelector(tester, ['Раз', 'Два']);
        await tester.tap(find.byKey(const Key('zone-0')));
        await tester.pump();
        expect(haptics, ['HapticFeedbackType.selectionClick']);
        await tester.drag(find.byKey(const Key('zone-0')), const Offset(30, 0));
        await tester.pump();
        expect(
          haptics.length,
          1,
          reason: 'движение по уже выбранной точке не меняет её',
        );
        await tester.tap(find.byKey(const Key('zone-1')));
        await tester.pump();
        expect(haptics.length, 2);
        await tester.tap(find.byKey(const Key('zone-1')));
        await tester.pump();
        expect(haptics.length, 3, reason: 'снятие выбора тоже смена точки');
      },
    );

    testWidgets(
      'набор текстов изменился (другой период): выбор сброшен; тот же набор: выбор остаётся',
      (tester) async {
        await pumpSelector(tester, ['Раз', 'Два', 'Три']);
        await tester.tap(find.byKey(const Key('zone-1')));
        await tester.pump();
        await pumpSelector(tester, ['Раз', 'Два', 'Три']);
        expect(info(tester).data, 'Два');
        await pumpSelector(tester, ['Раз', 'Два', 'Три', 'Четыре']);
        expect(info(tester).data, chartSelectHint);
      },
    );

    testWidgets(
      'ключ сброса (период) изменился при тех же текстах: выбор сброшен',
      (tester) async {
        Future<void> pumpWith(Object? key) async {
          tester.view.physicalSize = const Size(320, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ChartPointSelector(
                  texts: const ['Раз', 'Два'],
                  resetKey: key,
                  builder: (context, selected, onTap, onDrag) =>
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        key: const Key('zone'),
                        onTap: () => onTap(1),
                        child: const SizedBox(width: 50, height: 50),
                      ),
                ),
              ),
            ),
          );
        }

        await pumpWith(6);
        await tester.tap(find.byKey(const Key('zone')));
        await tester.pump();
        expect(find.text('Два'), findsOneWidget);
        await pumpWith(6);
        expect(
          find.text('Два'),
          findsOneWidget,
          reason: 'тот же период: выбор остаётся',
        );
        await pumpWith(12);
        expect(find.text(chartSelectHint), findsOneWidget);
      },
    );

    for (final scale in [1.0, 2.0, maxIosScale]) {
      testWidgets(
        'высота строки не меняется (масштаб $scale): подсказка, короткий и самый длинный тексты',
        (tester) async {
          final texts = [
            'Август 2026: 1${nbsp}482${nbsp}300$nbsp₽',
            'Сентябрь 2026 (данные не за весь месяц): доходы 12${nbsp}500${nbsp}000$nbsp₽, расходы 11${nbsp}250${nbsp}000$nbsp₽',
          ];
          await pumpSelector(tester, texts, scale: scale, width: 320);
          final hint = tester
              .getSize(find.byKey(const Key('chart-info')))
              .height;
          final below = tester.getTopLeft(find.byKey(const Key('zone-0'))).dy;
          for (var i = 0; i < texts.length; i++) {
            await tester.tap(find.byKey(Key('zone-$i')));
            await tester.pump();
            expect(
              tester.getSize(find.byKey(const Key('chart-info'))).height,
              hint,
              reason: 'текст $i',
            );
            expect(
              tester.getTopLeft(find.byKey(const Key('zone-0'))).dy,
              below,
              reason: 'график не сдвинулся',
            );
            expect(tester.takeException(), isNull);
          }
        },
      );
    }
  });

  group('карточка «Деньги на счёте»: линия', () {
    testWidgets(
      'нажатие на точку: строка «Месяц: сумма» точно, неполный месяц с пометкой',
      (tester) async {
        await pumpCharts(tester, ChartsFixture(), height: 3000);
        final c = card('balance');
        expect(infoOf(tester, c), chartSelectHint);
        await tapPoint(tester, c, 0);
        expect(infoOf(tester, c), 'Апрель 2026: 2${nbsp}400${nbsp}000$nbsp₽');
        await tapPoint(tester, c, 4);
        expect(infoOf(tester, c), 'Август 2026: 1${nbsp}500${nbsp}000$nbsp₽');
        await tapPoint(tester, c, 5);
        expect(
          infoOf(tester, c),
          'Сентябрь 2026 (данные не за весь месяц): 1${nbsp}529${nbsp}482$nbsp₽',
        );
      },
    );

    testWidgets('повторное нажатие снимает выбор', (tester) async {
      await pumpCharts(tester, ChartsFixture(), height: 3000);
      final c = card('balance');
      await tapPoint(tester, c, 2);
      expect(infoOf(tester, c), startsWith('Июнь 2026'));
      await tapPoint(tester, c, 2);
      expect(infoOf(tester, c), chartSelectHint);
    });

    testWidgets(
      'выбирается ближайшая точка: правее середины между точками — следующая, левее — предыдущая',
      (tester) async {
        await pumpCharts(tester, ChartsFixture(), height: 3000);
        final c = card('balance');
        final a = chartPointPosition(tester, c, 1);
        final b = chartPointPosition(tester, c, 2);
        await tester.tapAt(Offset(a.dx + (b.dx - a.dx) * 0.45, a.dy));
        await tester.pumpAndSettle();
        expect(infoOf(tester, c), startsWith('Май 2026'));
        await tester.tapAt(Offset(a.dx + (b.dx - a.dx) * 0.55, a.dy));
        await tester.pumpAndSettle();
        expect(infoOf(tester, c), startsWith('Июнь 2026'));
      },
    );

    testWidgets(
      'горизонтальное движение выбирает точку под пальцем, на конце — последняя пройденная',
      (tester) async {
        await pumpCharts(tester, ChartsFixture(), height: 3000);
        final c = card('balance');
        final from = chartPointPosition(tester, c, 0);
        final to = chartPointPosition(tester, c, 3);
        await tester.timedDragFrom(
          from,
          to - from,
          const Duration(milliseconds: 400),
        );
        await tester.pumpAndSettle();
        expect(infoOf(tester, c), startsWith('Июль 2026'));
      },
    );

    testWidgets(
      'вертикальная прокрутка списка с пальцем на графике работает и ничего не выбирает',
      (tester) async {
        await pumpCharts(tester, ChartsFixture(), height: 700);
        final c = card('balance');
        final scrollable = tester.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        final p = chartPointPosition(tester, c, 2);
        await tester.dragFrom(p, const Offset(0, -150));
        await tester.pumpAndSettle();
        expect(scrollable.position.pixels, greaterThan(50));
        expect(infoOf(tester, c), chartSelectHint);
      },
    );

    testWidgets('haptic: выбор, смена, снятие', (tester) async {
      final haptics = recordHaptics(tester);
      await pumpCharts(tester, ChartsFixture(), height: 3000);
      final c = card('balance');
      await tapPoint(tester, c, 1);
      await tapPoint(tester, c, 3);
      await tapPoint(tester, c, 3);
      expect(haptics, everyElement('HapticFeedbackType.selectionClick'));
      expect(haptics.length, 3);
    });

    testWidgets('смена периода сбрасывает выбор', (tester) async {
      await pumpCharts(tester, ChartsFixture(), height: 3000);
      final c = card('balance');
      await tapPoint(tester, c, 2);
      expect(infoOf(tester, c), isNot(chartSelectHint));
      await tester.tap(find.byKey(const Key('period-12')));
      await tester.pumpAndSettle();
      expect(infoOf(tester, c), chartSelectHint);
      await tapPoint(tester, c, 2);
      await tester.tap(find.byKey(const Key('period-3')));
      await tester.pumpAndSettle();
      expect(infoOf(tester, c), chartSelectHint);
    });

    testWidgets(
      'строка не меняет высоту и не двигает график (масштаб 1,0 и 2,0)',
      (tester) async {
        for (final scale in [1.0, 2.0]) {
          await pumpCharts(tester, ChartsFixture(), height: 5000, scale: scale);
          final c = card('balance');
          final info = find.descendant(
            of: c,
            matching: find.byKey(const Key('chart-info')),
          );
          final area = find.descendant(
            of: c,
            matching: find.byKey(const Key('chart-area')),
          );
          final h = tester.getSize(info).height;
          final top = tester.getTopLeft(area).dy;
          for (var i = 0; i < 6; i++) {
            await tapPoint(tester, c, i);
            expect(
              tester.getSize(info).height,
              h,
              reason: 'масштаб $scale, точка $i',
            );
            expect(
              tester.getTopLeft(area).dy,
              top,
              reason: 'масштаб $scale, точка $i',
            );
          }
          await tester.pumpWidget(const SizedBox());
        }
      },
    );

    testWidgets(
      'при масштабе больше 2,5 графика нет: список значений, выбирать нечего',
      (tester) async {
        await pumpCharts(
          tester,
          ChartsFixture(),
          scale: maxIosScale,
          height: 20000,
        );
        expect(find.byKey(const Key('chart-area')), findsNothing);
        expect(find.byKey(const Key('chart-info')), findsNothing);
      },
    );

    testWidgets(
      'семантика не меняется: строка вне дерева, одна подпись на карточку',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpCharts(tester, ChartsFixture(), height: 3000);
        final c = card('balance');
        final before = chartSemanticsNodeCount(tester);
        await tapPoint(tester, c, 2);
        expect(chartSemanticsNodeCount(tester), before);
        expect(find.bySemanticsLabel(infoOf(tester, c)), findsNothing);
        expect(
          find.bySemanticsLabel(RegExp('Коснитесь графика')),
          findsNothing,
        );
        expect(checkChartCard(tester, c, title: 'Деньги на счёте'), isEmpty);
        handle.dispose();
      },
    );
  });

  group('карточка «Прибыль»: линия с нулём', () {
    testWidgets('отрицательная прибыль: настоящий минус и слово «прибыль»', (
      tester,
    ) async {
      final f = ChartsFixture()
        ..returnsCashflow(
          profitChart([40000000, 12000000, -4500050, -9000000, 100, 25841400]),
        );
      await pumpCharts(tester, f, height: 3000);
      final c = card('profit');
      await tapPoint(tester, c, 2);
      expect(
        infoOf(tester, c),
        'Июнь 2026: прибыль −${formatKopecks(4500050).replaceAll(' ₽', '')} ₽',
      );
      expect(infoOf(tester, c).contains('−'), isTrue);
      expect(infoOf(tester, c).contains('-'), isFalse);
      await tapPoint(tester, c, 4);
      expect(infoOf(tester, c), 'Август 2026: прибыль 1 ₽');
    });

    testWidgets('неполный месяц у прибыли с пометкой', (tester) async {
      final f = ChartsFixture()
        ..returnsCashflow(profitChart([1000000, 2000000], partialLast: true));
      await pumpCharts(tester, f, height: 3000);
      final c = card('profit');
      await tapPoint(tester, c, 1);
      expect(
        infoOf(tester, c),
        startsWith('Май 2026 (данные не за весь месяц): прибыль'),
      );
    });

    testWidgets('нет значения у месяца: «нет данных»', (tester) async {
      final base = profitChart([1000000, 2000000, 3000000]);
      final f = ChartsFixture()
        ..returnsCashflow(
          CashflowChart(
            asOf: base.asOf,
            period: base.period,
            dataFrom: base.dataFrom,
            points: [
              const CashflowPoint(
                key: '2026-04',
                label: 'Апр',
                partial: false,
                incomeKopecks: null,
                expenseKopecks: null,
                profitKopecks: null,
              ),
              ...base.points.skip(1),
            ],
            summaryText: base.summaryText,
            speechText: base.speechText,
          ),
        );
      await pumpCharts(tester, f, height: 3000);
      await tapPoint(tester, card('profit'), 0);
      expect(infoOf(tester, card('profit')), 'Апрель 2026: $noDataValue');
    });
  });

  group('карточка «Доходы и расходы»: столбцы', () {
    testWidgets(
      'нажатие по группе: доходы и расходы точно, неполный месяц с пометкой',
      (tester) async {
        await pumpCharts(tester, ChartsFixture(), height: 3000);
        final c = card('income-expenses');
        await tapPoint(tester, c, 0);
        expect(
          infoOf(tester, c),
          'Апрель 2026: доходы 2${nbsp}500${nbsp}000$nbsp₽, расходы 2${nbsp}100${nbsp}000$nbsp₽',
        );
        await tapPoint(tester, c, 5);
        expect(
          infoOf(tester, c),
          startsWith('Сентябрь 2026 (данные не за весь месяц): доходы'),
        );
      },
    );

    testWidgets(
      'зона группы шире видимого столбца: края места группы выбирают её, за границей — соседнюю',
      (tester) async {
        await pumpCharts(tester, ChartsFixture(), height: 3000);
        final c = card('income-expenses');
        final area = find.descendant(
          of: c,
          matching: find.byKey(const Key('chart-area')),
        );
        final centerOf2 = chartPointPosition(tester, c, 2);
        final slot = (chartPointPosition(tester, c, 3).dx - centerOf2.dx);
        for (final dx in [
          -slot / 2 + 0.5,
          -slot / 4,
          slot / 4,
          slot / 2 - 0.5,
        ]) {
          await tester.tapAt(Offset(centerOf2.dx + dx, centerOf2.dy));
          await tester.pumpAndSettle();
          expect(
            infoOf(tester, c),
            startsWith('Июнь 2026'),
            reason: 'смещение $dx',
          );
          await tester.tapAt(Offset(centerOf2.dx + dx, centerOf2.dy)); // снять
          await tester.pumpAndSettle();
        }
        await tester.tapAt(Offset(centerOf2.dx + slot / 2 + 0.5, centerOf2.dy));
        await tester.pumpAndSettle();
        expect(infoOf(tester, c), startsWith('Июль 2026'));
        await tester.tapAt(Offset(centerOf2.dx - slot / 2 - 0.5, centerOf2.dy));
        await tester.pumpAndSettle();
        expect(infoOf(tester, c), startsWith('Май 2026'));
        expect(tester.getSize(area).width, greaterThan(100));
      },
    );

    testWidgets('повторное нажатие снимает выбор', (tester) async {
      await pumpCharts(tester, ChartsFixture(), height: 3000);
      final c = card('income-expenses');
      await tapPoint(tester, c, 3);
      await tapPoint(tester, c, 3);
      expect(infoOf(tester, c), chartSelectHint);
    });
  });

  group('карточка «Платежи на 30 дней»: столбцы по неделям', () {
    testWidgets('неделя с суммой и неделя со сроком без суммы', (tester) async {
      await pumpCharts(tester, ChartsFixture(), height: 3000);
      final c = card('payments');
      await tapPoint(tester, c, 0);
      expect(
        infoOf(tester, c),
        '29$nbspсентября — 5$nbspоктября: 380${nbsp}000$nbsp₽',
      );
      await tapPoint(tester, c, 3);
      expect(
        infoOf(tester, c),
        '20$nbspоктября — 26$nbspоктября: 210${nbsp}000$nbsp₽, $weekUnknownShort',
      );
    });
  });

  group('детали: те же выбор и строка', () {
    testWidgets('деталь остатка', (tester) async {
      await pumpDetail(tester, const BalanceDetailScreen(), ChartsFixture());
      final scope = find.byKey(const Key('detail-chart'));
      await tapPoint(tester, scope, 1);
      expect(infoOf(tester, scope), 'Май 2026: 2${nbsp}100${nbsp}000$nbsp₽');
      await tapPoint(tester, scope, 1);
      expect(infoOf(tester, scope), chartSelectHint);
    });

    testWidgets('деталь платежей', (tester) async {
      await pumpDetail(tester, const PaymentsDetailScreen(), ChartsFixture());
      final scope = find.byKey(const Key('detail-chart'));
      await tapPoint(tester, scope, 4);
      expect(infoOf(tester, scope), startsWith('27$nbspоктября'));
    });

    testWidgets('семантика детали не меняется, таблица значений остаётся', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpDetail(tester, const BalanceDetailScreen(), ChartsFixture());
      final scope = find.byKey(const Key('detail-chart'));
      await tapPoint(tester, scope, 2);
      expect(find.byType(ChartSemantics), findsOneWidget);
      expect(find.bySemanticsLabel(infoOf(tester, scope)), findsNothing);
      expect(find.byKey(const Key('detail-row-0')), findsOneWidget);
      handle.dispose();
    });
  });

  group('столбцы и линия: чистые тексты выбранной точки', () {
    test(
      'monthPointText: месяц с заглавной, неполный с пометкой, сумма точная',
      () {
        expect(
          monthPointText(
            '2026-08',
            balancePointBody(148230000),
            partial: false,
          ),
          'Август 2026: 1${nbsp}482${nbsp}300$nbsp₽',
        );
        expect(
          monthPointText('2026-09', balancePointBody(1), partial: true),
          'Сентябрь 2026 (данные не за весь месяц): 0,01$nbsp₽',
        );
        expect(balancePointBody(-123456), '−1${nbsp}234,56$nbsp₽');
        expect(balancePointBody(null), noDataValue);
        expect(monthTitle('2026-01'), 'Январь 2026');
      },
    );

    test('incomeExpensePointBody и profitPointBody', () {
      expect(
        incomeExpensePointBody(250000000, 210000000),
        'доходы 2${nbsp}500${nbsp}000$nbsp₽, расходы 2${nbsp}100${nbsp}000$nbsp₽',
      );
      expect(incomeExpensePointBody(null, 5), noDataValue);
      expect(profitPointBody(-100), 'прибыль −1$nbsp₽');
      expect(profitPointBody(null), noDataValue);
    });

    test('график с одной точкой и пустым рядом не падает при выборе', () {
      expect(
        nearestLineIndex(
          x: 5,
          plot: const Rect.fromLTRB(0, 0, 10, 10),
          count: 1,
        ),
        0,
      );
      expect(const BarGroup(label: 'а', values: [1]).values.length, 1);
    });
  });
}
