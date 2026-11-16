import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app/app/money_loader.dart';
import 'package:app/app/skeleton.dart';
import 'package:app/app/skeleton_layouts.dart';
import 'package:app/app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

// Серые заглушки с бегущей полосой: период и старт полосы (чистые функции и виджет), режимы без анимации, семантика («Загрузка»
// одна на блок), цвета из темы, раскладки (высоты при обычном и крупном шрифте).

// одна тема на все кадры теста: новая ThemeData при каждой пересборке запускала бы анимацию смены темы, и это считалось бы тикером
final ThemeData testTheme = buildAppTheme();

Duration ms(num v) => Duration(microseconds: (v * 1000).round());

Widget host(
  Widget child, {
  bool disableAnimations = false,
  double scale = 1.0,
  bool tickers = true,
  double width = 390,
  ThemeData? theme,
}) => MaterialApp(
  theme: theme ?? testTheme,
  home: MediaQuery(
    data: MediaQueryData(
      disableAnimations: disableAnimations,
      textScaler: TextScaler.linear(scale),
    ),
    child: TickerMode(
      enabled: tickers,
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: SingleChildScrollView(child: child),
          ),
        ),
      ),
    ),
  ),
);

/// Включает анимацию заглушек на время теста (во всех тестах она выключена общей настройкой) и возвращает как было.
void animationsOn() {
  final before = moneyLoaderAnimationsEnabled;
  moneyLoaderAnimationsEnabled = true;
  addTearDown(() => moneyLoaderAnimationsEnabled = before);
}

Finder get skeletonFinder => find.byType(Skeleton);

SkeletonState stateOf(WidgetTester tester) =>
    tester.state<SkeletonState>(skeletonFinder.first);

CustomPaint paintOf(WidgetTester tester) => tester.widget<CustomPaint>(
  find
      .descendant(of: skeletonFinder.first, matching: find.byType(CustomPaint))
      .first,
);

const Widget oneBar = Skeleton(child: SkeletonBar(height: 20));

/// Цвет пикселя (x, y) рисунка заглушки (внутри `RepaintBoundary` самой заглушки).
Future<Color> pixel(WidgetTester tester, int x, int y) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find
        .descendant(
          of: skeletonFinder.first,
          matching: find.byType(RepaintBoundary),
        )
        .first,
  );
  late Color color;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final Uint8List b = data.buffer.asUint8List();
    final i = (y * image.width + x) * 4;
    color = Color.fromARGB(b[i + 3], b[i], b[i + 1], b[i + 2]);
    image.dispose();
  });
  return color;
}

void main() {
  group('период и положение полосы (чистые функции)', () {
    test('период 1,4 с', () {
      expect(skeletonPeriod, const Duration(milliseconds: 1400));
    });

    test('доля прохода: 0 в начале, 0,25 / 0,5 / 0,75 по четвертям, снова 0 через период', () {
      expect(skeletonProgressAt(Duration.zero), 0);
      expect(skeletonProgressAt(ms(350)), closeTo(0.25, 1e-9));
      expect(skeletonProgressAt(ms(700)), closeTo(0.5, 1e-9));
      expect(skeletonProgressAt(ms(1050)), closeTo(0.75, 1e-9));
      expect(skeletonProgressAt(ms(1400)), 0);
      expect(skeletonProgressAt(ms(1400 + 350)), closeTo(0.25, 1e-9));
      expect(skeletonProgressAt(ms(1400 * 7 + 700)), closeTo(0.5, 1e-9));
      expect(skeletonProgressAt(ms(1399.999)), lessThan(1));
    });

    test('полоса идёт слева направо с постоянной скоростью: в начале целиком за левым краем, в конце целиком за правым', () {
      const w = 400.0;
      const stripe = w * 0.45;
      expect(skeletonStripeFraction, 0.45);
      expect(skeletonStripeLeft(0, w), -stripe);
      expect(
        skeletonStripeLeft(0, w) + stripe,
        0,
        reason: 'правый край полосы у левого края области',
      );
      expect(skeletonStripeLeft(1, w), w);
      expect(skeletonStripeLeft(0.5, w), closeTo((-stripe + w) / 2, 1e-9));
      var last = skeletonStripeLeft(0, w);
      for (var i = 1; i <= 20; i++) {
        final x = skeletonStripeLeft(i / 20, w);
        expect(x, greaterThan(last));
        expect(x - last, closeTo((w + stripe) / 20, 1e-9));
        last = x;
      }
    });

    test('контраст небольшой: полоса не плотнее 0,6 на светлой теме и 0,1 на тёмной', () {
      expect(AppPalette.light.skeletonHighlightAlpha, 0.6);
      expect(AppPalette.dark.skeletonHighlightAlpha, 0.1);
    });
  });

  group('виджет с анимацией', () {
    testWidgets('полоса анимируется: тикер идёт, кадры запрашиваются', (
      tester,
    ) async {
      animationsOn();
      await tester.pumpWidget(host(oneBar));
      expect(stateOf(tester).animating, isTrue);
      expect(paintOf(tester).foregroundPainter, isA<SkeletonShimmerPainter>());
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pump(ms(350));
      final a = stateOf(tester).progress;
      await tester.pump(ms(350));
      final b = stateOf(tester).progress;
      expect(b, greaterThan(a));
      expect(b - a, closeTo(0.25, 1e-6));
    });

    testWidgets(
      'первый кадр — полоса у левого края (доля 0), и после первого тика тоже',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(oneBar));
        expect(stateOf(tester).progress, 0);
        await tester.pump();
        expect(stateOf(tester).progress, 0);
        await tester.pump(ms(350));
        expect(stateOf(tester).progress, closeTo(0.25, 1e-6));
      },
    );

    testWidgets(
      'долгий первый кадр (тикер ушёл вперёд на 5 с) не сдвигает: после первого тика полоса у левого края',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(oneBar));
        await tester.pump(const Duration(seconds: 5));
        expect(stateOf(tester).progress, 0);
        await tester.pump(ms(700));
        expect(stateOf(tester).progress, closeTo(0.5, 1e-6));
      },
    );

    testWidgets(
      'как бы поздно ни появилась заглушка, часы приложения не влияют: полоса с левого края',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpWidget(host(oneBar));
        expect(stateOf(tester).progress, 0);
        await tester.pump(ms(100));
        expect(stateOf(tester).progress, 0);
        await tester.pump(ms(1050));
        expect(stateOf(tester).progress, closeTo(0.75, 1e-6));
      },
    );

    testWidgets(
      'период: через 1,4 с полоса снова у левого края и идёт дальше',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(oneBar));
        await tester.pump(ms(10));
        await tester.pump(ms(1400));
        expect(stateOf(tester).progress, closeTo(0, 1e-6));
        await tester.pump(ms(1750));
        expect(stateOf(tester).progress, closeTo(0.25, 1e-6));
      },
    );

    testWidgets('перестроения родителя фазу не сбрасывают и не сдвигают', (
      tester,
    ) async {
      animationsOn();
      await tester.pumpWidget(host(oneBar));
      await tester.pump(ms(10));
      var elapsed = 0;
      for (var i = 0; i < 5; i++) {
        await tester.pumpWidget(host(oneBar, scale: 1.0 + i * 0.1));
        await tester.pump(ms(200));
        elapsed += 200;
        expect(
          stateOf(tester).progress,
          closeTo(skeletonProgressAt(ms(elapsed)), 1e-6),
          reason: 'после $elapsed мс и $i перестроений',
        );
      }
    });

    testWidgets(
      'повторное появление (удалили и показали снова) — снова с левого края',
      (tester) async {
        animationsOn();
        for (var round = 0; round < 3; round++) {
          await tester.pumpWidget(host(oneBar));
          expect(stateOf(tester).progress, 0, reason: 'появление $round');
          await tester.pump(ms(10));
          await tester.pump(ms(900));
          expect(stateOf(tester).progress, greaterThan(0.5));
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 3));
        }
      },
    );

    testWidgets(
      'экран не виден (TickerMode выключен): тикер молчит; включили — полоса с левого края',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(oneBar, tickers: false));
        await tester.pump(const Duration(seconds: 5));
        expect(tester.binding.transientCallbackCount, 0);
        await tester.pumpWidget(host(oneBar));
        expect(stateOf(tester).progress, 0);
        await tester.pump(ms(10));
        expect(stateOf(tester).progress, 0);
        await tester.pump(ms(350));
        expect(stateOf(tester).progress, closeTo(0.25, 1e-6));
      },
    );

    testWidgets('экран скрыли и показали снова: полоса снова с левого края', (
      tester,
    ) async {
      animationsOn();
      await tester.pumpWidget(host(oneBar));
      await tester.pump(ms(10));
      await tester.pump(ms(900));
      expect(stateOf(tester).progress, greaterThan(0.5));
      await tester.pumpWidget(host(oneBar, tickers: false));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpWidget(host(oneBar));
      await tester.pump(ms(10));
      expect(stateOf(tester).progress, 0);
      await tester.pump(ms(350));
      expect(stateOf(tester).progress, closeTo(0.25, 1e-6));
    });

    testWidgets('виджет удалён: тикера не остаётся', (tester) async {
      animationsOn();
      await tester.pumpWidget(host(oneBar));
      await tester.pump(ms(100));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets(
      'перерисовка привязана к тикам: слушатель рисовальщика получает сигнал на каждом кадре цикла',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(oneBar));
        final painter = paintOf(tester).foregroundPainter!;
        var signals = 0;
        painter.addListener(() => signals++);
        await tester.pump();
        await tester.pump(ms(100));
        await tester.pump(ms(100));
        expect(signals, greaterThanOrEqualTo(2));
      },
    );

    testWidgets(
      'контроль: с включённой анимацией pumpAndSettle на заглушке не завершается (потому её и выключают в тестах)',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(oneBar));
        Object? error;
        try {
          await tester.pumpAndSettle(
            const Duration(milliseconds: 100),
            EnginePhase.sendSemanticsUpdate,
            const Duration(seconds: 2),
          );
        } on FlutterError catch (e) {
          error = e;
        }
        expect(error, isNotNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  });

  group('режимы без анимации', () {
    testWidgets(
      '«Уменьшить движение»: статичные серые блоки, тикера и полосы нет, pumpAndSettle завершается',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(oneBar, disableAnimations: true));
        expect(stateOf(tester).animating, isFalse);
        expect(paintOf(tester).foregroundPainter, isNull);
        await tester.pump(const Duration(seconds: 3));
        expect(tester.binding.transientCallbackCount, 0);
        await tester.pumpAndSettle();
        expect(stateOf(tester).progress, 0);
        // блок на месте и серый
        expect(find.byType(SkeletonBar), findsOneWidget);
      },
    );

    testWidgets('настройка тестов выключена: тоже статичные блоки без тикера', (
      tester,
    ) async {
      expect(moneyLoaderAnimationsEnabled, isFalse);
      await tester.pumpWidget(host(oneBar));
      expect(stateOf(tester).animating, isFalse);
      expect(paintOf(tester).foregroundPainter, isNull);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpAndSettle();
    });

    testWidgets(
      'включили «Уменьшить движение» на ходу: полоса исчезает, тикер освобождён; выключили — снова идёт с левого края',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(host(oneBar));
        await tester.pump(ms(10));
        await tester.pump(ms(500));
        expect(stateOf(tester).animating, isTrue);
        await tester.pumpWidget(host(oneBar, disableAnimations: true));
        expect(stateOf(tester).animating, isFalse);
        await tester.pump(const Duration(seconds: 1));
        expect(tester.binding.transientCallbackCount, 0);
        await tester.pumpWidget(host(oneBar));
        expect(stateOf(tester).animating, isTrue);
        expect(stateOf(tester).progress, 0);
      },
    );
  });

  group('рисунок полосы', () {
    testWidgets(
      'в начале прохода полоса за левым краем: цвет везде серый из темы; в середине в центре светлее, у краёв серый',
      (tester) async {
        animationsOn();
        await tester.pumpWidget(
          host(const Skeleton(child: SkeletonBar(height: 20)), width: 200),
        );
        await tester.pump(ms(10));
        await tester.pump(ms(0));
        final gray = testTheme.colorScheme.surfaceContainerHighest;
        for (final x in [2, 100, 197]) {
          final c = await pixel(tester, x, 10);
          expect(c.toARGB32(), gray.toARGB32(), reason: 'x=$x в начале');
        }
        await tester.pump(ms(700));
        final center = await pixel(tester, 100, 10);
        final edge = await pixel(tester, 2, 10);
        expect(edge.toARGB32(), gray.toARGB32());
        expect(
          center.computeLuminance(),
          greaterThan(gray.computeLuminance()),
          reason: 'в середине прохода полоса светлее серого блока',
        );
        // контраст небольшой: светлее серого, но заметно темнее белого
        expect(center.computeLuminance(), lessThan(1.0));
        final white = testTheme.colorScheme.surface;
        expect(
          (center.r - gray.r).abs(),
          lessThan(
            (white.r - gray.r).abs() * AppPalette.light.skeletonHighlightAlpha +
                0.01,
          ),
        );
        // в конце прохода полоса за правым краем
        await tester.pump(ms(690));
        final late = await pixel(tester, 197, 10);
        final lateCenter = await pixel(tester, 100, 10);
        expect(lateCenter.toARGB32(), gray.toARGB32());
        expect(late.toARGB32(), gray.toARGB32());
      },
    );

    testWidgets(
      'цвета из темы: серый блок берётся из схемы темы, полоса из палитры темы (светлая и тёмная)',
      (tester) async {
        animationsOn();
        for (final brightness in Brightness.values) {
          final palette = AppPalette.of(brightness);
          final custom = buildAppTheme(brightness).copyWith(
            colorScheme: buildAppTheme(brightness).colorScheme
                .copyWith(surfaceContainerHighest: const Color(0xFF304050)),
          );
          await tester.pumpWidget(
            host(
              const Skeleton(child: SkeletonBar(height: 20)),
              width: 200,
              theme: custom,
            ),
          );
          await tester.pump(ms(10));
          await tester.pump(ms(700));
          expect(
            (await pixel(tester, 2, 10)).toARGB32(),
            const Color(0xFF304050).toARGB32(),
            reason: 'блок, $brightness',
          );
          final painter =
              paintOf(tester).foregroundPainter! as SkeletonShimmerPainter;
          expect(
            painter.highlight.toARGB32(),
            palette.skeletonHighlight
                .withValues(alpha: palette.skeletonHighlightAlpha)
                .toARGB32(),
            reason: 'полоса, $brightness',
          );
        }
      },
    );

    testWidgets(
      'рисовальщик закрашивает всю область заглушки одним прямоугольником с градиентом',
      (tester) async {
        final canvas = TestRecordingCanvas();
        final painter = SkeletonShimmerPainter(
          progress: ValueNotifier(0.5),
          highlight: const Color(0x99FFFFFF),
        );
        painter.paint(canvas, const Size(200, 40));
        final rects = canvas.invocations.where(
          (i) => i.invocation.memberName == #drawRect,
        );
        expect(rects.length, 1);
        final args = rects.single.invocation.positionalArguments;
        expect(args[0], const Rect.fromLTWH(0, 0, 200, 40));
        expect((args[1] as Paint).shader, isNotNull);
        // пустая область ничего не рисует
        final empty = TestRecordingCanvas();
        painter.paint(empty, Size.zero);
        expect(empty.invocations, isEmpty);
      },
    );

    test('перерисовка нужна при смене доли прохода или цвета, иначе нет', () {
      final p = ValueNotifier<double>(0);
      final a = SkeletonShimmerPainter(progress: p, highlight: Colors.white);
      expect(
        a.shouldRepaint(
          SkeletonShimmerPainter(progress: p, highlight: Colors.white),
        ),
        isFalse,
      );
      expect(
        a.shouldRepaint(
          SkeletonShimmerPainter(progress: p, highlight: Colors.black),
        ),
        isTrue,
      );
      expect(
        a.shouldRepaint(
          SkeletonShimmerPainter(
            progress: ValueNotifier(0),
            highlight: Colors.white,
          ),
        ),
        isTrue,
      );
    });
  });

  group('семантика', () {
    testWidgets(
      'одна подпись «Загрузка» на весь блок, рисунок и тексты внутри вне семантики',
      (tester) async {
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(
          host(
            const Skeleton(
              child: Column(
                children: [SkeletonBar(height: 20), Text('внутренний текст')],
              ),
            ),
          ),
        );
        expect(find.bySemanticsLabel('Загрузка'), findsOneWidget);
        expect(moneyLoaderLabel, 'Загрузка');
        expect(find.bySemanticsLabel('внутренний текст'), findsNothing);
        handle.dispose();
      },
    );

    testWidgets('в каждой раскладке ровно одна подпись «Загрузка»', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      for (final layout in const <Widget>[
        InsightCardSkeleton(),
        BalanceCardSkeleton(),
        DeadlineCardSkeleton(),
        ChartCardSkeleton(),
        DetailSkeleton(),
        DebtorsSkeleton(),
      ]) {
        await tester.pumpWidget(host(layout));
        expect(
          find.bySemanticsLabel('Загрузка'),
          findsOneWidget,
          reason: '${layout.runtimeType}',
        );
        expect(skeletonFinder, findsOneWidget);
        expect(find.byType(MoneyLoader), findsNothing);
      }
      handle.dispose();
    });
  });

  group('серый блок', () {
    testWidgets(
      'цвет из темы, радиус 8 у полосы текста и 12 у области, ширина по доле',
      (tester) async {
        await tester.pumpWidget(
          host(
            const Column(
              children: [
                SkeletonBar(height: 20, widthFactor: 0.5),
                SkeletonBar.area(height: 100),
              ],
            ),
            width: 200,
          ),
        );
        final boxes = tester
            .widgetList<Container>(
              find.descendant(
                of: find.byType(SkeletonBar),
                matching: find.byType(Container),
              ),
            )
            .toList();
        final text = boxes[0].decoration! as BoxDecoration;
        final area = boxes[1].decoration! as BoxDecoration;
        expect(text.color, testTheme.colorScheme.surfaceContainerHighest);
        expect(area.color, testTheme.colorScheme.surfaceContainerHighest);
        expect(text.borderRadius, BorderRadius.circular(8));
        expect(area.borderRadius, BorderRadius.circular(12));
        expect(skeletonBarRadius, 8);
        expect(skeletonAreaRadius, 12);
        expect(
          tester.getSize(find.byType(SkeletonBar).at(0)),
          const Size(200, 20),
        );
        expect(
          tester
              .getSize(
                find.descendant(
                  of: find.byType(SkeletonBar).at(0),
                  matching: find.byType(Container),
                ),
              )
              .width,
          100,
        );
        expect(
          tester.getSize(find.byType(SkeletonBar).at(1)),
          const Size(200, 100),
        );
      },
    );

    testWidgets(
      'полоса текста растёт вместе с крупным шрифтом, но не больше чем вдвое; область не растёт',
      (tester) async {
        for (final e in {
          1.0: 20.0,
          1.5: 30.0,
          2.0: 40.0,
          3.1176: 40.0,
        }.entries) {
          await tester.pumpWidget(
            host(
              const Column(
                children: [
                  SkeletonBar(height: 20),
                  SkeletonBar.area(height: 100),
                ],
              ),
              scale: e.key,
            ),
          );
          expect(
            tester.getSize(find.byType(SkeletonBar).at(0)).height,
            e.value,
            reason: 'масштаб ${e.key}',
          );
          expect(tester.getSize(find.byType(SkeletonBar).at(1)).height, 100);
        }
        expect(skeletonMaxTextScale, 2.0);
      },
    );
  });

  group('раскладки: высоты при обычном шрифте (по настоящим карточкам, допуск проверяют тесты экранов)', () {
    const expected = <String, ({Widget layout, double height})>{
      'insight': (layout: InsightCardSkeleton(), height: 114),
      'balance': (layout: BalanceCardSkeleton(), height: 114),
      'deadline': (layout: DeadlineCardSkeleton(), height: 134),
    };

    testWidgets('карточки с оболочкой: высота и ширина по родителю', (
      tester,
    ) async {
      for (final e in expected.entries) {
        await tester.pumpWidget(host(e.value.layout));
        final size = tester.getSize(find.byWidget(e.value.layout));
        expect(size.width, 390, reason: e.key);
        expect(size.height, e.value.height, reason: e.key);
      }
    });

    testWidgets(
      'содержимое карточек «Графиков»: число + строка + область + строки значений',
      (tester) async {
        // 28 + 8 + 14, затем 16 + область, затем 16 + строки (14 каждая, между ними 10)
        Future<double> h(Widget w) async {
          await tester.pumpWidget(host(w));
          return tester.getSize(find.byWidget(w)).height;
        }

        expect(
          await h(const ChartCardSkeleton()),
          50 + 16 + 200 + 16 + 5 * 14 + 4 * 10,
        );
        expect(
          await h(const ChartCardSkeleton(areaHeight: 0, rows: 7)),
          50 + 16 + 7 * 14 + 6 * 10,
        );
        expect(
          await h(const ChartCardSkeleton(areaHeight: 200, rows: 0)),
          50 + 16 + 200,
        );
        expect(await h(const ChartCardSkeleton(areaHeight: 0, rows: 0)), 50);
        expect(
          await h(const DetailSkeleton()),
          50 + 16 + 300 + 16 + 10 * 18 + 9 * 14,
        );
        expect(await h(const DetailSkeleton(areaHeight: 0, rows: 0)), 50);
        // сумма и две строки (72), 24, заголовок 20, 12, затем строки по 18 + 8 + 14 = 40, между строками 34
        expect(
          await h(const DebtorsSkeleton()),
          72 + 24 + 20 + 12 + 5 * 40 + 4 * 34,
        );
        expect(await h(const DebtorsSkeleton(rows: 1)), 72 + 24 + 20 + 12 + 40);
      },
    );

    testWidgets(
      'строки: слева длинная, справа короткая («имя и сумма»); без split чередуются по длине',
      (tester) async {
        await tester.pumpWidget(
          host(
            const SkeletonRows(count: 2, rowHeight: 18, split: true),
            width: 300,
          ),
        );
        final bars = find.byType(SkeletonBar);
        expect(bars, findsNWidgets(4));
        final left = tester.getRect(bars.at(0));
        final right = tester.getRect(bars.at(1));
        expect(left.left, 0);
        expect(right.right, 300);
        expect(left.width, greaterThan(right.width));
        await tester.pumpWidget(host(const SkeletonRows(count: 3), width: 300));
        final w = [
          for (var i = 0; i < 3; i++)
            tester
                .getSize(
                  find.descendant(
                    of: find.byType(SkeletonBar).at(i),
                    matching: find.byType(Container),
                  ),
                )
                .width,
        ];
        expect(w, [300, 240, 300]);
      },
    );

    testWidgets('крупный шрифт: полосы растут, область нет, переполнения нет', (
      tester,
    ) async {
      for (final scale in [1.0, 2.0, 3.1176]) {
        for (final w in [320.0, 360.0, 402.0]) {
          await tester.pumpWidget(
            host(
              const Column(
                children: [
                  InsightCardSkeleton(),
                  BalanceCardSkeleton(),
                  DeadlineCardSkeleton(),
                  ChartCardSkeleton(),
                  DetailSkeleton(),
                  DebtorsSkeleton(),
                ],
              ),
              scale: scale,
              width: w,
            ),
          );
          expect(
            tester.takeException(),
            isNull,
            reason: 'масштаб $scale, ширина $w',
          );
        }
      }
    });
  });
}
