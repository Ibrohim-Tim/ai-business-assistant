import 'dart:math' as math;
import 'dart:ui' show ClipOp;

import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/app/theme.dart';
import 'package:app/app/ui/chart_motion.dart';
import 'package:app/features/charts/ui/chart_colors.dart';
import 'package:app/features/charts/ui/chart_painters.dart';
import 'package:app/features/charts/ui/chart_widgets.dart';
import 'package:app/features/expenses/data/expenses_models.dart';
import 'package:app/features/expenses/ui/expenses_widgets.dart';
import 'package:app/features/money/data/money_models.dart';
import 'package:app/features/money/ui/forecast_chart.dart';
import 'package:app/features/stores/data/stores_models.dart';
import 'package:app/features/stores/ui/stores_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/money_fixture.dart';
import '../support/roboto.dart';

// Этап Б3: появление и переход графиков. Движение включают сами тесты (общая настройка тестов его выключает) и возвращают назад.

/// Холст, который запоминает нужные вызовы: так проверяется, что именно нарисовано и сколько открыто.
class _Rec implements Canvas {
  final arcs = <({double start, double sweep, Color color, double width})>[];
  final rrects = <Rect>[];
  final clips = <Rect>[];
  final rects = <Rect>[];
  final calls = <String>[];

  @override
  void drawArc(Rect rect, double start, double sweep, bool center, Paint p) =>
      arcs.add((
        start: start,
        sweep: sweep,
        color: p.color,
        width: p.strokeWidth,
      ));

  @override
  void drawRRect(RRect rrect, Paint paint) => rrects.add(rrect.outerRect);

  @override
  void drawRect(Rect rect, Paint paint) => rects.add(rect);

  @override
  void clipRect(
    Rect rect, {
    ClipOp clipOp = ClipOp.intersect,
    bool doAntiAlias = true,
  }) => clips.add(rect);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add(invocation.memberName.toString());
    return null;
  }
}

const _a = Color(0xFFAA0000);
const _b = Color(0xFF00AA00);
const _c = Color(0xFF0000AA);

DonutPainter donut(
  List<double> f, {
  double progress = 1,
  List<Color>? colors,
}) => DonutPainter(
  fractions: f,
  colors: colors ?? const [_a, _b, _c],
  track: Colors.grey,
  gap: 0,
  background: Colors.white,
  progress: progress,
);

ExpenseCategoryRow row(String name, int rank, int bps) => ExpenseCategoryRow(
  name: name,
  colorRank: rank,
  needsReview: false,
  amountKopecks: bps * 100,
  shareBps: bps,
  changeKopecks: null,
  changeBps: null,
  direction: ChangeDirection.flat,
);

void main() {
  setUpAll(loadRoboto);
  setUp(() {
    final before = moneyLoaderAnimationsEnabled;
    moneyLoaderAnimationsEnabled = true;
    addTearDown(() => moneyLoaderAnimationsEnabled = before);
  });

  test(
    'значения из задания: появление 700 мс easeOutCubic, переход 400 мс',
    () {
      expect(chartAppearDuration, const Duration(milliseconds: 700));
      expect(chartAppearCurve, Curves.easeOutCubic);
      expect(chartMorphDuration, const Duration(milliseconds: 400));
    },
  );

  group('чистые функции круга', () {
    test('доли: сумма 1, отрицательные и нулевые не рисуются', () {
      expect(donutFractions([50, 30, 20]), [0.5, 0.3, 0.2]);
      expect(donutFractions([100, -20, 0]), [1.0, 0.0, 0.0]);
      expect(donutFractions([]), isEmpty);
      expect(donutFractions([0, 0]), isEmpty);
    });

    test('перетекание долей: границы хода и недостающие сегменты', () {
      expect(lerpFractions([0.5, 0.5], [1.0], 0), [0.5, 0.5]);
      expect(lerpFractions([0.5, 0.5], [1.0], 1), [1.0]);
      final mid = lerpFractions([0.5, 0.5], [1.0], 0.5);
      expect(mid, hasLength(2));
      expect(mid[0], closeTo(0.75, 1e-9));
      expect(mid[1], closeTo(0.25, 1e-9));
      // лишний сегмент вырастает из нуля
      final grow = lerpFractions([1.0], [0.4, 0.6], 0.5);
      expect(grow[0], closeTo(0.7, 1e-9));
      expect(grow[1], closeTo(0.3, 1e-9));
      // из пустого круга
      final fromEmpty = lerpFractions(const [], [1.0], 0.25);
      expect(fromEmpty.single, closeTo(0.25, 1e-9));
    });

    test(
      'цвета перетекания: у вырастающего сегмента с первого кадра свой цвет',
      () {
        final grow = lerpColors(const [_a], const [_b, _c], 0.01);
        expect(grow, hasLength(2));
        expect(grow[1], _c);
        expect(lerpColors(const [_a], const [_b], 1), const [_b]);
        expect(lerpColors(const [_a], const [_b], 0), const [_a]);
        expect(
          lerpColors(const [_a], const [_b], 0.5).single,
          Color.lerp(_a, _b, 0.5),
        );
      },
    );
  });

  group('рисунок круга по ходу появления', () {
    double swept(_Rec c) => c.arcs.skip(1).fold(0.0, (s, a) => s + a.sweep);

    test('ход 0: только дорожка', () {
      final c = _Rec();
      donut([0.5, 0.3, 0.2], progress: 0).paint(c, const Size(100, 100));
      expect(c.arcs, hasLength(1));
      expect(c.arcs.single.sweep, closeTo(2 * math.pi, 1e-9));
    });

    test('ход 0.5: открыта ровно половина окружности, сегменты по порядку', () {
      final c = _Rec();
      donut([0.5, 0.3, 0.2], progress: 0.5).paint(c, const Size(100, 100));
      expect(swept(c), closeTo(math.pi, 1e-9));
      expect(c.arcs[1].start, closeTo(-math.pi / 2, 1e-9));
      expect(
        c.arcs[1].sweep,
        closeTo(math.pi, 1e-9),
        reason: 'первый сегмент 50%',
      );
      expect(c.arcs, hasLength(2), reason: 'остальные ещё не открыты');
    });

    test('ход 0.65: первый сегмент целиком, второй частично', () {
      final c = _Rec();
      donut([0.5, 0.3, 0.2], progress: 0.65).paint(c, const Size(100, 100));
      expect(c.arcs, hasLength(3));
      expect(c.arcs[2].sweep, closeTo(2 * math.pi * 0.15, 1e-9));
      expect(c.arcs[2].color.toARGB32(), _b.toARGB32());
    });

    test('ход 1: все три сегмента целиком', () {
      final c = _Rec();
      donut([0.5, 0.3, 0.2]).paint(c, const Size(100, 100));
      expect(c.arcs, hasLength(4));
      expect(swept(c), closeTo(2 * math.pi, 1e-9));
    });

    test('нулевая доля посреди ряда не обрывает рисование следующих', () {
      final c = _Rec();
      donut([0.5, 0.0, 0.5]).paint(c, const Size(100, 100));
      expect(swept(c), closeTo(2 * math.pi, 1e-9));
      expect(c.arcs.skip(1).map((a) => a.color.toARGB32()).toList(), [
        _a.toARGB32(),
        _c.toARGB32(),
      ]);
    });

    test('зазоры между сегментами видны, только когда дуга до них открыта', () {
      DonutPainter withGap(double p) => DonutPainter(
        fractions: const [0.5, 0.5],
        colors: const [_a, _b],
        track: Colors.grey,
        gap: 4,
        background: Colors.white,
        progress: p,
      );
      int cuts(double p) {
        final c = _Rec();
        withGap(p).paint(c, const Size(100, 100));
        return c.arcs.where((a) => a.color == Colors.white).length;
      }

      expect(cuts(0.25), 1, reason: 'виден зазор у начала первого сегмента');
      expect(cuts(0.75), 2);
      expect(cuts(1), 2);
    });

    test('перерисовка при смене хода и долей', () {
      expect(
        donut([1.0], progress: 0.2).shouldRepaint(donut([1.0], progress: 0.3)),
        isTrue,
      );
      expect(donut([1.0]).shouldRepaint(donut([1.0])), isFalse);
      expect(donut([0.6, 0.4]).shouldRepaint(donut([0.5, 0.5])), isTrue);
    });
  });

  group('круг расходов: кадры', () {
    final first = [row('Аренда', 0, 5000), row('Зарплата', 1, 3000)];
    const other = ExpenseOther(count: 2, amountKopecks: 200000, shareBps: 2000);

    Widget host(
      List<ExpenseCategoryRow> cats, {
      ExpenseOther? other,
      Object? key,
      bool reduce = false,
    }) => MaterialApp(
      theme: _theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
        child: child!,
      ),
      home: Scaffold(
        body: Center(
          child: ExpensesDonut(
            categories: cats,
            other: other,
            size: 200,
            centerKey: key,
            center: Text('итого $key', key: const Key('total')),
          ),
        ),
      ),
    );

    DonutPainter painter(WidgetTester t) =>
        t
                .widget<CustomPaint>(
                  find.descendant(
                    of: find.byType(ExpensesDonut),
                    matching: find.byType(CustomPaint),
                  ),
                )
                .painter!
            as DonutPainter;

    testWidgets('первое появление: кадры t=0, середина, конец', (t) async {
      await t.pumpWidget(host(first, other: other, key: 1));
      expect(painter(t).progress, 0);
      await t.pump(chartAppearDuration ~/ 2);
      final mid = painter(t).progress;
      expect(mid, closeTo(Curves.easeOutCubic.transform(0.5), 0.02));
      await t.pump(chartAppearDuration);
      expect(painter(t).progress, 1);
      await t.pumpAndSettle();
    });

    testWidgets('доли на этом пути не меняются, пока идёт появление', (
      t,
    ) async {
      await t.pumpWidget(host(first, other: other, key: 1));
      await t.pump(const Duration(milliseconds: 100));
      expect(painter(t).fractions, [0.5, 0.3, 0.2]);
      await t.pumpAndSettle();
    });

    testWidgets('смена долей: t=0 прежние, середина между, конец новые', (
      t,
    ) async {
      await t.pumpWidget(host(first, other: other, key: 1));
      await t.pumpAndSettle();
      final next = [row('Аренда', 0, 2000), row('Зарплата', 1, 8000)];
      await t.pumpWidget(host(next, key: 2));
      expect(painter(t).fractions, [0.5, 0.3, 0.2], reason: 'кадр 0 прежний');
      await t.pump(chartMorphDuration ~/ 2);
      final mid = painter(t).fractions;
      expect(mid, hasLength(3));
      expect(mid[0], lessThan(0.5));
      expect(mid[0], greaterThan(0.2));
      expect(mid[2], lessThan(0.2));
      expect(mid[2], greaterThan(0));
      expect(mid.fold<double>(0, (a, b) => a + b), closeTo(1, 1e-9));
      await t.pump(chartMorphDuration);
      expect(painter(t).fractions, [0.2, 0.8]);
      await t.pumpAndSettle();
    });

    testWidgets('смена посреди движения начинается с нарисованного сейчас', (
      t,
    ) async {
      await t.pumpWidget(host(first, other: other, key: 1));
      await t.pumpAndSettle();
      await t.pumpWidget(
        host([row('Аренда', 0, 1000), row('Зарплата', 1, 9000)], key: 2),
      );
      await t.pump(chartMorphDuration ~/ 2);
      final shown = painter(t).fractions;
      await t.pumpWidget(
        host([row('Аренда', 0, 5000), row('Зарплата', 1, 5000)], key: 3),
      );
      final restart = painter(t).fractions;
      for (var i = 0; i < shown.length; i++) {
        expect(
          restart[i],
          closeTo(shown[i], 1e-6),
          reason: 'сегмент $i без скачка',
        );
      }
      await t.pumpAndSettle();
      expect(painter(t).fractions, [0.5, 0.5]);
    });

    testWidgets('те же доли и тот же центр: ничего не запускается', (t) async {
      await t.pumpWidget(host(first, other: other, key: 1));
      await t.pumpAndSettle();
      await t.pumpWidget(host(first, other: other, key: 1));
      expect(t.hasRunningAnimations, isFalse);
    });

    testWidgets('центр: прежняя сумма растворяется, новая проступает', (
      t,
    ) async {
      await t.pumpWidget(host(first, other: other, key: 1));
      await t.pumpAndSettle();
      await t.pumpWidget(host(first, other: other, key: 2));
      expect(find.text('итого 1'), findsOneWidget);
      expect(find.text('итого 2'), findsOneWidget);
      await t.pump(chartMorphDuration ~/ 2);
      expect(find.text('итого 1'), findsOneWidget);
      await t.pump(chartMorphDuration);
      await t.pump();
      expect(find.text('итого 1'), findsNothing);
      expect(find.text('итого 2'), findsOneWidget);
    });

    testWidgets('«Уменьшить движение»: круг сразу целиком, смена мгновенная', (
      t,
    ) async {
      await t.pumpWidget(host(first, other: other, key: 1, reduce: true));
      expect(painter(t).progress, 1);
      await t.pumpWidget(host([row('Аренда', 0, 2000)], key: 2, reduce: true));
      expect(painter(t).fractions, [1.0]);
      expect(find.text('итого 1'), findsNothing);
      expect(t.hasRunningAnimations, isFalse);
    });

    testWidgets('флаг анимаций выключен: сразу конечный вид', (t) async {
      moneyLoaderAnimationsEnabled = false;
      await t.pumpWidget(host(first, other: other, key: 1));
      expect(painter(t).progress, 1);
    });
  });

  group('ChartMotion', () {
    Widget host(Object? key, void Function(double) onProgress) => MaterialApp(
      theme: _theme,
      home: ChartMotion(
        dataKey: key,
        builder: (_, p) {
          onProgress(p);
          return const SizedBox();
        },
      ),
    );

    testWidgets(
      'появление, затем перезапуск за 400 мс при смене ключа, а не при том же',
      (t) async {
        var progress = -1.0;
        await t.pumpWidget(host('a', (p) => progress = p));
        expect(progress, 0);
        await t.pump(chartAppearDuration ~/ 2);
        expect(progress, closeTo(Curves.easeOutCubic.transform(0.5), 0.02));
        await t.pump(chartAppearDuration);
        expect(progress, 1);
        await t.pumpWidget(host('a', (p) => progress = p));
        expect(progress, 1, reason: 'тот же ключ: не перезапускается');
        await t.pumpWidget(host('b', (p) => progress = p));
        expect(progress, 0, reason: 'другой ключ: рисуется заново');
        await t.pump(chartMorphDuration ~/ 2);
        expect(progress, closeTo(Curves.easeInOutCubic.transform(0.5), 0.02));
        await t.pump(chartMorphDuration);
        expect(progress, 1);
      },
    );

    testWidgets('флаг выключен: ход всегда 1', (t) async {
      moneyLoaderAnimationsEnabled = false;
      var progress = -1.0;
      await t.pumpWidget(host('a', (p) => progress = p));
      expect(progress, 1);
      await t.pumpWidget(host('b', (p) => progress = p));
      expect(progress, 1);
    });

    test('открытая область: слева направо, при 1 весь холст', () {
      const plot = Rect.fromLTRB(40, 10, 340, 190);
      const canvas = Size(360, 200);
      expect(leftToRightReveal(plot, 1, canvas), Offset.zero & canvas);
      final half = leftToRightReveal(plot, 0.5, canvas);
      expect(half.left, 0);
      expect(half.right, closeTo(40 - 8 + 316 * 0.5, 1e-9));
      expect(half.height, 200);
      expect(leftToRightReveal(plot, 0, canvas).right, closeTo(32, 1e-9));
    });
  });

  group('столбцы', () {
    test(
      'растут от нулевой линии: положительный снизу, отрицательный сверху',
      () {
        const bar = Rect.fromLTRB(10, 20, 30, 120);
        expect(grownBar(bar, 5, 1), bar);
        expect(grownBar(bar, 5, 0), const Rect.fromLTRB(10, 120, 30, 120));
        expect(grownBar(bar, 5, 0.5), const Rect.fromLTRB(10, 70, 30, 120));
        expect(grownBar(bar, -5, 0.5), const Rect.fromLTRB(10, 20, 30, 70));
        expect(grownBar(bar, -5, 0), const Rect.fromLTRB(10, 20, 30, 20));
      },
    );

    const plainGroups = [
      BarGroup(label: 'а', values: [100000, 40000]),
      BarGroup(label: 'б', values: [60000, 20000]),
    ];
    const markedGroups = [
      BarGroup(label: 'а', values: [100000, 40000]),
      BarGroup(label: 'б', values: [60000, 20000], unknownAbove: true),
    ];
    const barColors = [_a, _b];

    BarChartPainter painterAt(double progress, {bool unknown = false}) =>
        BarChartPainter(
          groups: unknown ? markedGroups : plainGroups,
          colors: barColors,
          textScaler: TextScaler.noScaling,
          labelStyle: const TextStyle(fontSize: 11),
          palette: ChartPalette.light,
          progress: progress,
        );

    test('высота столбцов пропорциональна ходу', () {
      final full = _Rec();
      painterAt(1).paint(full, const Size(300, 200));
      final half = _Rec();
      painterAt(0.5).paint(half, const Size(300, 200));
      expect(half.rrects, hasLength(full.rrects.length));
      for (var i = 0; i < full.rrects.length; i++) {
        expect(half.rrects[i].height, closeTo(full.rrects[i].height / 2, 1e-6));
        expect(half.rrects[i].bottom, closeTo(full.rrects[i].bottom, 1e-6));
      }
      final none = _Rec();
      painterAt(0).paint(none, const Size(300, 200));
      for (final r in none.rrects) {
        expect(r.height, 0);
      }
    });

    test('знак неизвестной суммы появляется только в конце', () {
      int calls(double p, {required bool unknown}) {
        final c = _Rec();
        painterAt(p, unknown: unknown).paint(c, const Size(300, 200));
        return c.calls.length;
      }

      expect(
        calls(1, unknown: true),
        greaterThan(calls(0.99, unknown: true)),
        reason: 'пунктирная рамка и «?» только при ходе 1',
      );
      expect(calls(1, unknown: false), calls(0.99, unknown: false));
    });

    test('перерисовка при смене хода', () {
      expect(painterAt(0.2).shouldRepaint(painterAt(0.3)), isTrue);
      expect(painterAt(1).shouldRepaint(painterAt(1)), isFalse);
    });
  });

  group('линии', () {
    LineChartPainter painterAt(double progress) => LineChartPainter(
      values: const [100000, 120000, 90000, 150000],
      labels: const ['а', 'б', 'в', 'г'],
      partialLast: false,
      textScaler: TextScaler.noScaling,
      labelStyle: const TextStyle(fontSize: 11),
      palette: ChartPalette.light,
      progress: progress,
    );

    test(
      'линия выводится слева направо: правый край области растёт с ходом',
      () {
        double right(double p) {
          final c = _Rec();
          painterAt(p).paint(c, const Size(300, 200));
          return c.clips.single.right;
        }

        expect(right(0), lessThan(right(0.5)));
        expect(right(0.5), lessThan(right(1)));
        expect(right(1), 300);
        expect(right(0), lessThan(60));
      },
    );

    test('перерисовка при смене хода', () {
      expect(painterAt(0.2).shouldRepaint(painterAt(0.4)), isTrue);
      expect(painterAt(1).shouldRepaint(painterAt(1)), isFalse);
    });
  });

  group('экраны с графиками подключены к одному ходу', () {
    Widget app(Widget child) => MaterialApp(
      theme: _theme,
      home: Scaffold(body: SizedBox(width: 320, child: child)),
    );

    CustomPaint paintOf(WidgetTester t, Type of) => t.widget<CustomPaint>(
      find
          .descendant(of: find.byType(of), matching: find.byType(CustomPaint))
          .first,
    );

    testWidgets('линия, столбцы, столбцы магазинов, прогноз: ход 0 → 1', (
      t,
    ) async {
      t.view.physicalSize = const Size(400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final stores = [
        StoreMonth.fromJson({
          'month': '2026-01',
          'by_store': [
            {'store_id': 'a', 'revenue_kopecks': 100000},
          ],
        }),
        StoreMonth.fromJson({
          'month': '2026-02',
          'by_store': [
            {'store_id': 'a', 'revenue_kopecks': 150000},
          ],
        }),
      ];
      await t.pumpWidget(
        app(
          ListView(
            children: [
              const LineChartView(
                values: [100000, 120000, 90000],
                labels: ['а', 'б', 'в'],
                partialLast: false,
              ),
              BarChartView(
                groups: const [
                  BarGroup(label: 'а', values: [100000]),
                  BarGroup(label: 'б', values: [50000]),
                ],
                colors: const [_a],
              ),
              StoreRevenueBars(months: stores, order: const ['a']),
              ForecastChart(report: MoneyForecast.fromJson(forecastJson(30))),
            ],
          ),
        ),
      );
      double progressOf(Type of) =>
          ((paintOf(t, of).painter as dynamic).progress as double);
      for (final type in [
        LineChartView,
        BarChartView,
        StoreRevenueBars,
        ForecastChart,
      ]) {
        expect(progressOf(type), 0, reason: '$type в начале');
      }
      await t.pump(chartAppearDuration ~/ 2);
      // рисунок, а не только ход: столбцы магазинов ниже полной высоты, прогноз открыт не целиком
      final storeHalf = _Rec();
      paintOf(
        t,
        StoreRevenueBars,
      ).painter!.paint(storeHalf, const Size(300, 170));
      final forecastHalf = _Rec();
      paintOf(
        t,
        ForecastChart,
      ).painter!.paint(forecastHalf, const Size(300, 236));
      expect(forecastHalf.clips.single.right, lessThan(300));
      for (final type in [
        LineChartView,
        BarChartView,
        StoreRevenueBars,
        ForecastChart,
      ]) {
        final p = progressOf(type);
        expect(p, greaterThan(0.5), reason: '$type на середине');
        expect(p, lessThan(1), reason: '$type на середине');
      }
      await t.pump(chartAppearDuration);
      final storeFull = _Rec();
      paintOf(
        t,
        StoreRevenueBars,
      ).painter!.paint(storeFull, const Size(300, 170));
      expect(storeHalf.rects, isNotEmpty);
      final bar = storeHalf.rects.firstWhere((r) => r.width < 300);
      final fullBar = storeFull.rects.firstWhere((r) => r.width < 300);
      expect(bar.height, lessThan(fullBar.height));
      final forecastFull = _Rec();
      paintOf(
        t,
        ForecastChart,
      ).painter!.paint(forecastFull, const Size(300, 236));
      expect(forecastFull.clips.single.right, 300);
      for (final type in [
        LineChartView,
        BarChartView,
        StoreRevenueBars,
        ForecastChart,
      ]) {
        expect(progressOf(type), 1, reason: '$type в конце');
      }
    });
  });
}

final ThemeData _theme = buildAppTheme();
