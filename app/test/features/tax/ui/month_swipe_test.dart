import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/core/format/month_grid.dart';
import 'package:app/features/tax/ui/month_swipe.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Листание месяцев по сетке: свайп, бросок, вертикальный жест, граница диапазона, направление и длительность сдвига, «Уменьшить движение».

class Host extends StatefulWidget {
  const Host({
    super.key,
    this.first = const YearMonth(2026, 12),
    this.min = const YearMonth(2026, 11),
    this.max = const YearMonth(2027, 4),
    this.shifts,
    this.scroll = false,
  });

  final YearMonth first;
  final YearMonth min;
  final YearMonth max;
  final List<int>? shifts;
  final bool scroll;

  @override
  State<Host> createState() => HostState();
}

class HostState extends State<Host> {
  late YearMonth month = widget.first;

  @override
  Widget build(BuildContext context) {
    final swipe = MonthSwipe(
      key: const Key('swipe'),
      month: month,
      canBack: month > widget.min,
      canForward: month < widget.max,
      onShift: (n) {
        widget.shifts?.add(n);
        setState(() => month = month.addMonths(n));
      },
      child: SizedBox(
        key: Key('grid-${month.year}-${month.month}'),
        height: month.month.isEven ? 300 : 360,
        width: double.infinity,
        child: Center(child: Text('сетка ${month.year}-${month.month}')),
      ),
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: MediaQueryData(
          disableAnimations: WidgetsBinding
              .instance
              .platformDispatcher
              .accessibilityFeatures
              .disableAnimations,
        ),
        child: Align(
          alignment: Alignment.topCenter,
          child: widget.scroll
              ? SizedBox(
                  height: 400,
                  child: ListView(
                    key: const Key('list'),
                    children: [swipe, const SizedBox(height: 1200)],
                  ),
                )
              : swipe,
        ),
      ),
    );
  }
}

Future<List<int>> pump(
  WidgetTester t, {
  YearMonth first = const YearMonth(2026, 12),
  YearMonth min = const YearMonth(2026, 11),
  YearMonth max = const YearMonth(2027, 4),
  bool scroll = false,
  bool motion = true,
}) async {
  final before = moneyLoaderAnimationsEnabled;
  moneyLoaderAnimationsEnabled = true;
  if (!motion) moneyLoaderAnimationsEnabled = false;
  addTearDown(() => moneyLoaderAnimationsEnabled = before);
  final shifts = <int>[];
  await t.pumpWidget(
    Host(first: first, min: min, max: max, shifts: shifts, scroll: scroll),
  );
  return shifts;
}

Finder grid(int year, int month) => find.byKey(Key('grid-$year-$month'));

YearMonth shown(WidgetTester t) => t.state<HostState>(find.byType(Host)).month;

const swipeArea = Key('swipe');

void main() {
  group('жест', () {
    testWidgets('палец влево листает вперёд, вправо назад', (t) async {
      final shifts = await pump(t);
      await t.drag(find.byKey(swipeArea), const Offset(-120, 0));
      await t.pumpAndSettle();
      expect(shifts, [1]);
      expect(shown(t), const YearMonth(2027, 1));
      await t.drag(find.byKey(swipeArea), const Offset(120, 0));
      await t.pumpAndSettle();
      expect(shifts, [1, -1]);
      expect(shown(t), const YearMonth(2026, 12));
    });

    testWidgets(
      'короткий медленный жест не листает, короткий быстрый бросок листает',
      (t) async {
        final shifts = await pump(t);
        // три шага по 12 pt (всего 36 < 40) с паузой 100 мс: скорость около 90 pt/с
        var g = await t.startGesture(t.getCenter(find.byKey(swipeArea)));
        for (var i = 0; i < 3; i++) {
          await g.moveBy(
            const Offset(-12, 0),
            timeStamp: Duration(milliseconds: 100 * (i + 1)),
          );
          await t.pump(const Duration(milliseconds: 100));
        }
        await g.up();
        await t.pumpAndSettle();
        expect(shifts, isEmpty, reason: 'меньше 40 pt и медленно');
        // те же 36 pt за 9 мс: около 4000 pt/с
        g = await t.startGesture(t.getCenter(find.byKey(swipeArea)));
        for (var i = 0; i < 3; i++) {
          await g.moveBy(
            const Offset(-12, 0),
            timeStamp: Duration(milliseconds: 4000 + 3 * (i + 1)),
          );
        }
        await g.up(timeStamp: const Duration(milliseconds: 4010));
        await t.pumpAndSettle();
        expect(shifts, [1], reason: 'быстро: от 300 pt/с');
      },
    );

    testWidgets('жест, начатый на пустом месте сетки, тоже листает', (t) async {
      final shifts = await pump(t);
      final corner = t.getTopLeft(find.byKey(swipeArea)) + const Offset(10, 10);
      await t.dragFrom(corner, const Offset(-150, 0));
      await t.pumpAndSettle();
      expect(shifts, [1]);
    });

    testWidgets(
      'медленный жест из нескольких шагов засчитывается по общему смещению',
      (t) async {
        final shifts = await pump(t);
        final g = await t.startGesture(t.getCenter(find.byKey(swipeArea)));
        // пять шагов по 12 pt с паузой 200 мс (скорость около 60 pt/с): общее смещение 60 pt и больше порога 40 pt
        for (var i = 0; i < 5; i++) {
          await g.moveBy(
            const Offset(-12, 0),
            timeStamp: Duration(milliseconds: 200 * (i + 1)),
          );
          await t.pump(const Duration(milliseconds: 200));
        }
        await g.up();
        await t.pumpAndSettle();
        expect(shifts, [1]);
      },
    );

    testWidgets('вертикальный жест прокручивает страницу и не листает месяц', (
      t,
    ) async {
      final shifts = await pump(t, scroll: true);
      final before = t.getTopLeft(find.byKey(swipeArea)).dy;
      await t.drag(find.byKey(swipeArea), const Offset(0, -150));
      await t.pumpAndSettle();
      expect(shifts, isEmpty);
      expect(shown(t), const YearMonth(2026, 12));
      expect(
        t.getTopLeft(find.byKey(swipeArea)).dy,
        lessThan(before - 100),
        reason: 'страница прокрутилась',
      );
    });

    testWidgets(
      'жест в основном по вертикали с лёгким сносом в сторону прокручивает, а не листает',
      (t) async {
        final shifts = await pump(t, scroll: true);
        await t.drag(find.byKey(swipeArea), const Offset(-30, -200));
        await t.pumpAndSettle();
        expect(shifts, isEmpty);
      },
    );
  });

  group('граница диапазона', () {
    for (final forward in [true, false]) {
      testWidgets(
        '${forward ? 'последний' : 'первый'} месяц: не листает, сетка подаётся в сторону жеста и возвращается',
        (t) async {
          final edge = forward
              ? const YearMonth(2027, 4)
              : const YearMonth(2026, 11);
          final shifts = await pump(t, first: edge);
          final home = t.getTopLeft(grid(edge.year, edge.month)).dx;
          await t.drag(find.byKey(swipeArea), Offset(forward ? -120 : 120, 0));
          await t.pump();
          var maxShift = 0.0;
          for (var i = 0; i < 20; i++) {
            await t.pump(const Duration(milliseconds: 16));
            final dx = t.getTopLeft(grid(edge.year, edge.month)).dx - home;
            expect(
              dx.sign == 0 || dx.sign == (forward ? -1 : 1),
              isTrue,
              reason: 'подача в сторону жеста',
            );
            if (dx.abs() > maxShift) maxShift = dx.abs();
          }
          expect(shifts, isEmpty);
          expect(shown(t), edge);
          expect(maxShift, inInclusiveRange(10, 14.5));
          await t.pumpAndSettle();
          expect(
            t.getTopLeft(grid(edge.year, edge.month)).dx,
            closeTo(home, 1e-6),
            reason: 'вернулась на место',
          );
        },
      );
    }

    testWidgets('без движения подачи нет', (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final shifts = await pump(t, first: const YearMonth(2027, 4));
      final home = t.getTopLeft(grid(2027, 4)).dx;
      await t.drag(find.byKey(swipeArea), const Offset(-120, 0));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 16));
        expect(t.getTopLeft(grid(2027, 4)).dx, home);
      }
      expect(shifts, isEmpty);
    });
  });

  group('анимация сдвига', () {
    testWidgets(
      'вперёд: новая сетка въезжает справа, прежняя уезжает влево, за 250 мс',
      (t) async {
        await pump(t);
        final width = t.getSize(find.byKey(swipeArea)).width;
        await t.drag(find.byKey(swipeArea), const Offset(-120, 0));
        await t.pump();
        await t.pump(calendarSwipeDuration ~/ 2);
        expect(grid(2026, 12), findsOneWidget, reason: 'прежняя ещё видна');
        expect(grid(2027, 1), findsOneWidget, reason: 'новая уже есть');
        final oldX = t.getTopLeft(grid(2026, 12)).dx;
        final newX = t.getTopLeft(grid(2027, 1)).dx;
        expect(oldX, inExclusiveRange(-width, 0));
        expect(newX, inExclusiveRange(0, width));
        await t.pump(
          calendarSwipeDuration ~/ 2 + const Duration(milliseconds: 20),
        );
        expect(
          grid(2026, 12),
          findsNothing,
          reason: 'через 250 мс прежней нет',
        );
        expect(t.getTopLeft(grid(2027, 1)).dx, 0);
      },
    );

    testWidgets('назад: зеркально, новая сетка слева', (t) async {
      await pump(t);
      final width = t.getSize(find.byKey(swipeArea)).width;
      await t.drag(find.byKey(swipeArea), const Offset(120, 0));
      await t.pump();
      await t.pump(calendarSwipeDuration ~/ 2);
      expect(t.getTopLeft(grid(2026, 12)).dx, inExclusiveRange(0, width));
      expect(t.getTopLeft(grid(2026, 11)).dx, inExclusiveRange(-width, 0));
    });

    testWidgets(
      'пока идёт сдвиг, обрезка стоит по границам области и не двигается с подачей',
      (t) async {
        await pump(t);
        Finder clip() => find.descendant(
          of: find.byKey(swipeArea),
          matching: find.byType(ClipRect),
        );
        await t.drag(find.byKey(swipeArea), const Offset(-120, 0));
        await t.pump();
        await t.pump(calendarSwipeDuration ~/ 2);
        expect(clip(), findsOneWidget);
        expect(t.widget<ClipRect>(clip()).clipBehavior, Clip.hardEdge);
        // обёртка листания и обрезка занимают одну область, а обе сетки видны только внутри неё
        expect(t.getRect(clip()), t.getRect(find.byKey(swipeArea)));
        expect(
          t.getTopLeft(grid(2027, 1)).dx,
          greaterThan(t.getRect(clip()).left),
        );
        expect(
          t.getRect(grid(2027, 1)).right,
          greaterThan(t.getRect(clip()).right),
          reason: 'входящая сетка частично за границей: без обрезки она рисовалась бы за ней',
        );
      },
    );

    testWidgets(
      'подача на границе: обрезка остаётся на месте, сетка внутри неё сдвигается',
      (t) async {
        final shifts = await pump(t, first: const YearMonth(2027, 4));
        final clipHome = t.getTopLeft(find.byType(ClipRect).last).dx;
        for (var i = 0; i < 2; i++) {
          await t.drag(find.byKey(swipeArea), const Offset(-120, 0));
          await t.pump();
          await t.pump(const Duration(milliseconds: 110));
          expect(
            t.getTopLeft(find.byType(ClipRect).last).dx,
            clipHome,
            reason: 'подача $i: обрезка не едет',
          );
          expect(
            t.getTopLeft(grid(2027, 4)).dx,
            lessThan(clipHome - 5),
            reason:
                'подача $i: сетка подалась (и второй раз тоже, повторный отказ запускает её заново)',
          );
          await t.pumpAndSettle();
        }
        expect(shifts, isEmpty);
      },
    );

    testWidgets(
      'в середине сдвига сетка ещё не на месте, к концу точно на месте',
      (t) async {
        await pump(t);
        await t.drag(find.byKey(swipeArea), const Offset(-120, 0));
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
        expect(t.getTopLeft(grid(2027, 1)).dx, greaterThan(0));
        await t.pump(const Duration(milliseconds: 230));
        expect(t.getTopLeft(grid(2027, 1)).dx, 0);
        expect(grid(2026, 12), findsNothing);
      },
    );

    testWidgets('высота меняется плавно: 5 и 6 недель', (t) async {
      await pump(t, first: const YearMonth(2026, 12));
      // декабрь 300, январь 360
      expect(t.getSize(find.byKey(swipeArea)).height, 300);
      await t.drag(find.byKey(swipeArea), const Offset(-120, 0));
      await t.pump();
      await t.pump(calendarSwipeDuration ~/ 2);
      final mid = t.getSize(find.byKey(swipeArea)).height;
      expect(mid, inExclusiveRange(300, 360));
      await t.pumpAndSettle();
      expect(t.getSize(find.byKey(swipeArea)).height, 360);
    });

    testWidgets('«Уменьшить движение»: смена мгновенная, одна сетка', (
      t,
    ) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final shifts = await pump(t);
      await t.drag(find.byKey(swipeArea), const Offset(-120, 0));
      await t.pump();
      await t.pump();
      expect(shifts, [1]);
      expect(grid(2026, 12), findsNothing);
      expect(grid(2027, 1), findsOneWidget);
      expect(t.getSize(find.byKey(swipeArea)).height, 360);
    });

    testWidgets('флаг тестов (без движения): мгновенно', (t) async {
      await pump(t, motion: false);
      await t.drag(find.byKey(swipeArea), const Offset(-120, 0));
      await t.pump();
      await t.pump();
      expect(grid(2026, 12), findsNothing);
    });

    test('константы: 250 мс, порог жеста', () {
      expect(calendarSwipeDuration, const Duration(milliseconds: 250));
      expect(calendarSwipeMinDistance, 40);
      expect(calendarSwipeMinVelocity, 300);
      expect(calendarNudgeDistance, 14);
    });
  });
}
