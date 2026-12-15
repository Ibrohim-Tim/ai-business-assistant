import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/app/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Панель вкладок уходит и возвращается плавно в такт переходу экрана: кадры на поддельных часах, без движения.

const Key _barKey = Key('bar');
const Key _leaving = Key('nav-bar-leaving');

void main() {
  setUp(() {
    final before = moneyLoaderAnimationsEnabled;
    moneyLoaderAnimationsEnabled = true;
    addTearDown(() => moneyLoaderAnimationsEnabled = before);
  });

  Widget host(bool visible, {bool reduce = false}) => MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
      child: child!,
    ),
    home: ShellFrame(
      visible: visible,
      body: const ColoredBox(color: Colors.white),
      bar: const SizedBox(key: _barKey, height: navBarHeight),
    ),
  );

  double opacityOfBar(WidgetTester tester) => tester
      .widget<Opacity>(
        find.ancestor(of: find.byKey(_barKey), matching: find.byType(Opacity)),
      )
      .opacity;

  double barTop(WidgetTester tester) =>
      tester.getTopLeft(find.byKey(_barKey)).dy;

  test('константы: в такт переходу экрана', () {
    expect(tabBarHideDuration, detailPushDuration);
    expect(tabBarShowDuration, detailPopDuration);
    expect(tabBarCurve, Curves.easeInOutCubic);
  });

  testWidgets('панель на месте: непрозрачна, у нижнего края', (tester) async {
    await tester.pumpWidget(host(true));
    expect(opacityOfBar(tester), 1);
    expect(barTop(tester), 600 - navBarHeight);
  });

  testWidgets(
    'уход: кадры t=0, середина, конец; панель сдвигается вниз и гаснет',
    (tester) async {
      await tester.pumpWidget(host(true));
      final restTop = barTop(tester);
      await tester.pumpWidget(host(false));
      // t=0: панель ещё видна поверх нижнего края, нажатия не принимает
      expect(find.byKey(_leaving), findsOneWidget);
      expect(opacityOfBar(tester), 1);
      expect(tester.widget<IgnorePointer>(find.byKey(_leaving)).ignoring, true);
      final startTop = barTop(tester);
      // раскладка изменилась сразу (окно выросло на высоту панели), а панель дорисована там, где стояла: скачка нет
      expect(startTop, restTop);

      await tester.pump(tabBarHideDuration ~/ 2);
      final mid = opacityOfBar(tester);
      expect(mid, greaterThan(0));
      expect(mid, lessThan(1));
      expect(barTop(tester), greaterThan(startTop));

      await tester.pump(tabBarHideDuration);
      await tester.pump();
      expect(find.byKey(_leaving), findsNothing);
      expect(find.byKey(_barKey), findsNothing);
    },
  );

  testWidgets('возврат: панель проступает за tabBarShowDuration', (
    tester,
  ) async {
    await tester.pumpWidget(host(false));
    expect(find.byKey(_barKey), findsNothing);
    await tester.pumpWidget(host(true));
    expect(opacityOfBar(tester), 0);
    final startTop = barTop(tester);
    await tester.pump(tabBarShowDuration ~/ 2);
    final mid = opacityOfBar(tester);
    expect(mid, greaterThan(0));
    expect(mid, lessThan(1));
    expect(barTop(tester), lessThan(startTop));
    await tester.pump(tabBarShowDuration);
    expect(opacityOfBar(tester), 1);
    expect(barTop(tester), lessThan(startTop));
  });

  testWidgets('смена посреди движения идёт от текущего значения, без скачка', (
    tester,
  ) async {
    await tester.pumpWidget(host(true));
    await tester.pumpWidget(host(false));
    await tester.pump(tabBarHideDuration ~/ 2);
    final mid = opacityOfBar(tester);
    await tester.pumpWidget(host(true));
    expect(opacityOfBar(tester), closeTo(mid, 1e-9));
    await tester.pump(tabBarShowDuration);
    expect(opacityOfBar(tester), 1);
  });

  testWidgets(
    'кривая: на четверти хода затухание по easeInOutCubic, не линейное',
    (tester) async {
      await tester.pumpWidget(host(true));
      await tester.pumpWidget(host(false));
      await tester.pump();
      const elapsed = Duration(milliseconds: 100);
      await tester.pump(elapsed);
      final t = elapsed.inMicroseconds / tabBarHideDuration.inMicroseconds;
      expect(
        opacityOfBar(tester),
        closeTo(1 - Curves.easeInOutCubic.transform(t), 0.02),
      );
    },
  );

  testWidgets(
    'перестройка с тем же значением посреди движения его не перезапускает',
    (tester) async {
      await tester.pumpWidget(host(true));
      await tester.pumpWidget(host(false));
      await tester.pump();
      await tester.pump(tabBarHideDuration ~/ 2);
      await tester.pumpWidget(host(false));
      await tester.pump(
        tabBarHideDuration ~/ 2 + const Duration(milliseconds: 20),
      );
      await tester.pump();
      expect(find.byKey(_leaving), findsNothing);
    },
  );

  testWidgets('без движения: только затухание за 150 мс, без сдвига', (
    tester,
  ) async {
    await tester.pumpWidget(host(true, reduce: true));
    final restTop = barTop(tester);
    await tester.pumpWidget(host(false, reduce: true));
    expect(barTop(tester), restTop);
    await tester.pump(reduceMotionPageFade ~/ 2);
    expect(barTop(tester), restTop);
    expect(opacityOfBar(tester), inExclusiveRange(0, 1));
    await tester.pump(reduceMotionPageFade);
    await tester.pump();
    expect(find.byKey(_leaving), findsNothing);
  });

  testWidgets('флаг анимаций выключен: мгновенно', (tester) async {
    moneyLoaderAnimationsEnabled = false;
    await tester.pumpWidget(host(true));
    await tester.pumpWidget(host(false));
    expect(find.byKey(_leaving), findsNothing);
    expect(find.byKey(_barKey), findsNothing);
    await tester.pumpWidget(host(true));
    expect(opacityOfBar(tester), 1);
  });
}
