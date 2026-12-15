import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/brand_transitions.dart';
import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/app/section_problem.dart';
import 'package:app/app/section_view.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/state/section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Этап Б2: переходы между вкладками и экранами, появление содержимого. Тесты включают движение (его выключает общая настройка тестов)
// и возвращают настройку обратно.

const Size _screen = Size(400, 800);

void main() {
  setUp(() {
    final before = moneyLoaderAnimationsEnabled;
    moneyLoaderAnimationsEnabled = true;
    addTearDown(() => moneyLoaderAnimationsEnabled = before);
  });

  Widget app(Widget home, {bool reduce = false, ThemeData? theme}) =>
      MaterialApp(
        theme: (theme ?? buildAppTheme()).copyWith(
          pageTransitionsTheme: appPageTransitionsTheme(reduceMotion: reduce),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
          child: child!,
        ),
        home: home,
      );

  test('значения из задания: вкладка 200 мс, содержимое 220 мс, без движения 150 мс', () {
    expect(tabSwitchFade, const Duration(milliseconds: 200));
    expect(contentFade, const Duration(milliseconds: 220));
    expect(reduceMotionPageFade, const Duration(milliseconds: 150));
    expect(tabSwitchCurve, Curves.easeInOut);
    expect(contentFadeCurve, Curves.easeOut);
  });

  group('вкладки: TabCrossFade', () {
    Widget tabs(int index) => TabCrossFade(
      currentIndex: index,
      children: [
        for (var i = 0; i < 3; i++)
          ColoredBox(
            key: Key('tab$i'),
            color: Colors.white,
            child: Center(child: Text('вкладка $i')),
          ),
      ],
    );

    double opacityOf(WidgetTester t, String key) {
      final fade = find.ancestor(
        of: find.byKey(Key(key)),
        matching: find.byType(FadeTransition),
      );
      return t.widget<FadeTransition>(fade.first).opacity.value;
    }

    testWidgets('в покое видна одна вкладка, остальные скрыты', (t) async {
      t.view.physicalSize = _screen;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(Scaffold(body: tabs(0))));
      expect(find.text('вкладка 0'), findsOneWidget);
      expect(find.text('вкладка 1'), findsNothing);
      expect(find.text('вкладка 2'), findsNothing);
    });

    testWidgets('кадры t=0, середина, конец: новая проступает над прежней', (
      t,
    ) async {
      t.view.physicalSize = _screen;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(Scaffold(body: tabs(0))));
      await t.pumpWidget(app(Scaffold(body: tabs(1))));
      // t = 0: обе в дереве, новая ещё невидима, прежняя непрозрачна
      expect(find.text('вкладка 0'), findsOneWidget);
      expect(find.text('вкладка 1'), findsOneWidget);
      expect(opacityOf(t, 'tab1'), 0);
      expect(opacityOf(t, 'tab0'), 1);
      // середина: новая частично, прежняя всё ещё непрозрачна (нет провала яркости)
      await t.pump(tabSwitchFade ~/ 2);
      final mid = opacityOf(t, 'tab1');
      expect(mid, greaterThan(0.2));
      expect(mid, lessThan(0.9));
      expect(opacityOf(t, 'tab0'), 1);
      // конец: прежняя скрыта, новая полностью видна
      await t.pump(tabSwitchFade);
      await t.pump();
      expect(find.text('вкладка 0'), findsNothing);
      expect(find.text('вкладка 1'), findsOneWidget);
      expect(opacityOf(t, 'tab1'), 1);
    });

    testWidgets('нажатия во время смены получает только новая вкладка', (
      t,
    ) async {
      t.view.physicalSize = _screen;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      var oldTaps = 0;
      var newTaps = 0;
      Widget two(int i) => TabCrossFade(
        currentIndex: i,
        children: [
          GestureDetector(
            onTap: () => oldTaps++,
            behavior: HitTestBehavior.opaque,
            child: const SizedBox.expand(key: Key('a')),
          ),
          GestureDetector(
            onTap: () => newTaps++,
            behavior: HitTestBehavior.opaque,
            child: const SizedBox.expand(key: Key('b')),
          ),
        ],
      );
      await t.pumpWidget(app(Scaffold(body: two(0))));
      await t.pumpWidget(app(Scaffold(body: two(1))));
      await t.pump(tabSwitchFade ~/ 2);
      await t.tapAt(const Offset(200, 400));
      expect(newTaps, 1);
      expect(oldTaps, 0);
      await t.pumpAndSettle();
    });

    testWidgets(
      'прежняя вкладка не принимает нажатий, даже где новая прозрачна',
      (t) async {
        t.view.physicalSize = _screen;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        var oldTaps = 0;
        Widget two(int i) => TabCrossFade(
          currentIndex: i,
          children: [
            GestureDetector(
              onTap: () => oldTaps++,
              behavior: HitTestBehavior.opaque,
              child: const SizedBox.expand(),
            ),
            const SizedBox.shrink(),
          ],
        );
        await t.pumpWidget(app(Scaffold(body: two(0))));
        await t.pumpWidget(app(Scaffold(body: two(1))));
        await t.pump(tabSwitchFade ~/ 2);
        await t.tapAt(const Offset(200, 400));
        expect(oldTaps, 0);
        await t.pumpAndSettle();
      },
    );

    testWidgets('тикеры идут только у видимых вкладок: скрытая стоит', (
      t,
    ) async {
      t.view.physicalSize = _screen;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final seen = <int, bool>{};
      Widget probe(int i) => Builder(
        builder: (context) {
          seen[i] = TickerMode.valuesOf(context).enabled;
          return Text('вкладка $i');
        },
      );
      Widget tabs3(int index) => TabCrossFade(
        currentIndex: index,
        children: [probe(0), probe(1), probe(2)],
      );
      await t.pumpWidget(app(Scaffold(body: tabs3(0))));
      expect(seen[0], isTrue);
      await t.pumpWidget(app(Scaffold(body: tabs3(1))));
      await t.pump(tabSwitchFade ~/ 2);
      expect(seen[0], isTrue, reason: 'прежняя тикает, пока затухает');
      expect(seen[1], isTrue);
      await t.pumpAndSettle();
      await t.pumpWidget(app(Scaffold(body: tabs3(1))));
      expect(seen[0], isFalse, reason: 'скрытая вкладка не тикает');
    });

    testWidgets('«Уменьшить движение»: смена мгновенная', (t) async {
      t.view.physicalSize = _screen;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(Scaffold(body: tabs(0)), reduce: true));
      await t.pumpWidget(app(Scaffold(body: tabs(2)), reduce: true));
      expect(find.text('вкладка 0'), findsNothing);
      expect(find.text('вкладка 2'), findsOneWidget);
      expect(opacityOf(t, 'tab2'), 1);
    });

    testWidgets('флаг анимаций выключен: смена мгновенная', (t) async {
      moneyLoaderAnimationsEnabled = false;
      t.view.physicalSize = _screen;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(Scaffold(body: tabs(0))));
      await t.pumpWidget(app(Scaffold(body: tabs(1))));
      expect(find.text('вкладка 0'), findsNothing);
      expect(find.text('вкладка 1'), findsOneWidget);
    });

    testWidgets('pumpAndSettle заканчивается, вкладки не зависают', (t) async {
      t.view.physicalSize = _screen;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(Scaffold(body: tabs(0))));
      await t.pumpWidget(app(Scaffold(body: tabs(2))));
      await t.pumpAndSettle();
      await t.pumpWidget(app(Scaffold(body: tabs(1))));
      await t.pumpAndSettle();
      expect(find.text('вкладка 1'), findsOneWidget);
      expect(find.text('вкладка 2'), findsNothing);
    });

    testWidgets('быстрая смена туда и обратно не оставляет лишнего', (t) async {
      t.view.physicalSize = _screen;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(Scaffold(body: tabs(0))));
      await t.pumpWidget(app(Scaffold(body: tabs(1))));
      await t.pump(const Duration(milliseconds: 50));
      await t.pumpWidget(app(Scaffold(body: tabs(0))));
      await t.pumpAndSettle();
      expect(find.text('вкладка 0'), findsOneWidget);
      expect(find.text('вкладка 1'), findsNothing);
    });
  });

  group('внутренние экраны: сдвиг iOS и кросс-фейд при «Уменьшить движение»', () {
    test('в теме есть переход для каждой платформы', () {
      final slide = appPageTransitionsTheme(reduceMotion: false);
      final fade = appPageTransitionsTheme(reduceMotion: true);
      for (final p in TargetPlatform.values) {
        expect(slide.builders[p], isA<SlidePageTransitionsBuilder>());
        expect(fade.builders[p], isA<FadePageTransitionsBuilder>());
      }
    });

    test('длительности берутся из brand_motion', () {
      const slide = SlidePageTransitionsBuilder();
      expect(slide.transitionDuration, detailPushDuration);
      expect(slide.reverseTransitionDuration, detailPopDuration);
      const fade = FadePageTransitionsBuilder();
      expect(fade.transitionDuration, reduceMotionPageFade);
      expect(fade.reverseTransitionDuration, reduceMotionPageFade);
    });

    Future<void> openSecond(WidgetTester t, {bool reduce = false}) async {
      t.view.physicalSize = _screen;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        app(
          Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  key: const Key('open'),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const Scaffold(
                        body: SizedBox.expand(key: Key('second')),
                      ),
                    ),
                  ),
                  child: const Text('открыть'),
                ),
              ),
            ),
          ),
          reduce: reduce,
        ),
      );
      await t.tap(find.byKey(const Key('open')));
      await t.pump();
    }

    testWidgets(
      'сдвиг: в начале справа за экраном, в середине на пути, в конце на месте',
      (t) async {
        await openSecond(t);
        await t.pump(const Duration(milliseconds: 1));
        final start = t.getTopLeft(find.byKey(const Key('second'))).dx;
        expect(start, greaterThan(_screen.width * 0.9));
        await t.pump(detailPushDuration ~/ 2);
        final mid = t.getTopLeft(find.byKey(const Key('second'))).dx;
        expect(mid, greaterThan(0));
        expect(mid, lessThan(start));
        await t.pumpAndSettle();
        expect(t.getTopLeft(find.byKey(const Key('second'))).dx, 0);
      },
    );

    testWidgets('свайп «назад» от левого края закрывает экран', (t) async {
      await openSecond(t);
      await t.pumpAndSettle();
      await t.dragFrom(const Offset(2, 400), const Offset(300, 0));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('second')), findsNothing);
    });

    testWidgets('нижняя страница уходит влево с параллаксом', (t) async {
      await openSecond(t);
      await t.pump(const Duration(milliseconds: 1));
      await t.pump(detailPushDuration ~/ 2);
      final underneath = t.getTopLeft(find.byKey(const Key('open'))).dx;
      expect(underneath, lessThan(_screen.width / 2 - 20));
      await t.pumpAndSettle();
    });

    testWidgets(
      '«Уменьшить движение»: без сдвига, проявление за 150 мс, без жеста',
      (t) async {
        await openSecond(t, reduce: true);
        await t.pump(const Duration(milliseconds: 1));
        expect(
          t.getTopLeft(find.byKey(const Key('second'))).dx,
          0,
          reason: 'сдвига нет',
        );
        final fadeOf = find.ancestor(
          of: find.byKey(const Key('second')),
          matching: find.byType(FadeTransition),
        );
        expect(
          t.widget<FadeTransition>(fadeOf.first).opacity.value,
          lessThan(0.1),
        );
        await t.pump(reduceMotionPageFade ~/ 2);
        final mid = t.widget<FadeTransition>(fadeOf.first).opacity.value;
        expect(mid, greaterThan(0.2));
        expect(mid, lessThan(0.9));
        await t.pump(reduceMotionPageFade);
        await t.pump();
        expect(find.byKey(const Key('open')), findsNothing);
        await t.dragFrom(const Offset(2, 400), const Offset(300, 0));
        await t.pumpAndSettle();
        expect(
          find.byKey(const Key('second')),
          findsOneWidget,
          reason: 'жеста «назад» в этом режиме нет',
        );
      },
    );
  });

  group('SectionView: появление содержимого', () {
    Widget view(Section<int> section, {bool reduce = false}) => app(
      Scaffold(
        body: SingleChildScrollView(
          child: Column(
            children: [
              SectionView<int>(
                section: section,
                onRetry: () {},
                skeleton: const SizedBox(key: Key('skeleton'), height: 80),
                builder: (n) => SizedBox(
                  key: const Key('body'),
                  width: 200,
                  height: 300,
                  child: Text('данные $n'),
                ),
              ),
              const SizedBox(key: Key('below'), height: 10),
            ],
          ),
        ),
      ),
      reduce: reduce,
    );

    double belowTop(WidgetTester t) =>
        t.getTopLeft(find.byKey(const Key('below'))).dy;

    testWidgets(
      'скелетон перетекает в данные, высота растёт плавно без рывка',
      (t) async {
        await t.pumpWidget(view(const Section<int>(loading: true)));
        expect(find.byKey(const Key('skeleton')), findsOneWidget);
        final before = belowTop(t);
        await t.pumpWidget(view(const Section<int>(data: 1)));
        // t = 0: оба в дереве, высота ещё прежняя
        expect(find.byKey(const Key('skeleton')), findsOneWidget);
        expect(find.byKey(const Key('body')), findsOneWidget);
        expect(belowTop(t), closeTo(before, 0.5));
        // середина: высота между старой и новой
        await t.pump(contentFade ~/ 2);
        final mid = belowTop(t);
        expect(mid, greaterThan(before + 1));
        expect(mid, lessThan(before + 300));
        // конец: скелетона нет, высота окончательная
        await t.pump(contentFade);
        await t.pump();
        expect(find.byKey(const Key('skeleton')), findsNothing);
        expect(belowTop(t), greaterThan(mid));
        await t.pumpAndSettle();
      },
    );

    testWidgets('обновление данных внутри одной фазы не анимируется', (
      t,
    ) async {
      await t.pumpWidget(view(const Section<int>(data: 1)));
      await t.pumpAndSettle();
      await t.pumpWidget(view(const Section<int>(data: 2)));
      expect(find.text('данные 2'), findsOneWidget);
      expect(find.text('данные 1'), findsNothing);
      // прежнего ребёнка нет: одна и та же фаза обновляется на месте, перекрёстного затухания нет
      expect(
        find.descendant(
          of: find.byType(AnimatedSwitcher),
          matching: find.byType(FadeTransition),
        ),
        findsOneWidget,
      );
    });

    testWidgets('«Уменьшить движение»: данные сразу, без затухания', (t) async {
      await t.pumpWidget(view(const Section<int>(loading: true), reduce: true));
      await t.pumpAndSettle();
      await t.pumpWidget(view(const Section<int>(data: 1), reduce: true));
      expect(find.byKey(const Key('skeleton')), findsNothing);
      expect(find.byKey(const Key('body')), findsOneWidget);
      expect(
        t.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher)).duration,
        Duration.zero,
      );
      expect(find.byType(AnimatedSize), findsNothing);
    });

    testWidgets('флаг анимаций выключен (как во всех тестах): данные сразу', (
      t,
    ) async {
      moneyLoaderAnimationsEnabled = false;
      await t.pumpWidget(view(const Section<int>(loading: true)));
      await t.pumpWidget(view(const Section<int>(data: 1)));
      expect(find.byKey(const Key('skeleton')), findsNothing);
      expect(find.byKey(const Key('body')), findsOneWidget);
      expect(find.byType(AnimatedSize), findsNothing);
    });

    testWidgets('данные сменяются скелетоном: высота уменьшается плавно', (
      t,
    ) async {
      await t.pumpWidget(view(const Section<int>(data: 1)));
      await t.pumpAndSettle();
      final before = belowTop(t);
      await t.pumpWidget(view(const Section<int>(loading: true)));
      expect(belowTop(t), closeTo(before, 0.5));
      await t.pump(contentFade ~/ 2);
      final mid = belowTop(t);
      expect(mid, lessThan(before - 1), reason: 'высота уже уменьшается');
      expect(mid, greaterThan(before - 300));
      await t.pumpAndSettle();
      expect(belowTop(t), lessThan(mid));
    });

    testWidgets('сбой сменяется загрузкой: перекрёстное затухание', (t) async {
      await t.pumpWidget(
        view(const Section<int>(failure: SectionFailure.network)),
      );
      await t.pumpAndSettle();
      await t.pumpWidget(view(const Section<int>(loading: true)));
      expect(find.byKey(const Key('skeleton')), findsOneWidget);
      expect(find.byType(SectionProblem), findsOneWidget);
      await t.pumpAndSettle();
      expect(find.byType(SectionProblem), findsNothing);
    });

    testWidgets('сбой сменяется данными тем же перетеканием', (t) async {
      await t.pumpWidget(
        view(const Section<int>(failure: SectionFailure.network)),
      );
      await t.pumpWidget(view(const Section<int>(data: 3)));
      await t.pump(contentFade ~/ 2);
      expect(find.byKey(const Key('body')), findsOneWidget);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('body')), findsOneWidget);
    });
  });
}
