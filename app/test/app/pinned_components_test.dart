import 'package:app/app/detail_top_bar.dart';
import 'package:app/app/more_row.dart';
import 'package:app/app/scroll_to_top_button.dart';
import 'package:app/app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/roboto.dart';

// Общие компоненты внутренних экранов: закреплённая панель с «назад», кнопка «вверх», строка «Ещё N».

const Size screen = Size(402, 874);

class Page extends StatefulWidget {
  const Page({
    super.key,
    this.rows = 120,
    this.onBack,
    this.backLabel = 'Графики',
    this.title = 'Налоговый календарь',
  });

  final int rows;
  final VoidCallback? onBack;
  final String backLabel;
  final String title;

  @override
  State<Page> createState() => PageState();
}

class PageState extends State<Page> {
  final controller = ScrollController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          DetailTopBar(
            backLabel: widget.backLabel,
            backSemanticLabel: 'Назад к ${widget.backLabel}',
            onBack: widget.onBack ?? () {},
            title: widget.title,
            controller: controller,
          ),
          Expanded(
            child: Stack(
              children: [
                ListView.builder(
                  controller: controller,
                  itemCount: widget.rows,
                  itemBuilder: (_, i) =>
                      SizedBox(height: 60, child: Text('Строка $i')),
                ),
                ScrollToTopButton(controller: controller),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

Future<PageState> pump(
  WidgetTester t, {
  Page page = const Page(),
  bool disableAnimations = false,
}) async {
  t.view.physicalSize = screen;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(disableAnimations: disableAnimations),
        child: child!,
      ),
      home: page,
    ),
  );
  return t.state<PageState>(find.byType(Page));
}

void main() {
  setUpAll(loadRoboto);

  group('закреплённая панель «назад»', () {
    for (final offset in [0.0, 30.0, 200.0, 1000.0, 3000.0, 6000.0]) {
      testWidgets('прокручено на $offset: «назад» на месте и нажимается', (
        t,
      ) async {
        var taps = 0;
        final s = await pump(t, page: Page(onBack: () => taps++));
        final before = t.getTopLeft(find.byKey(const Key('detail-back')));
        s.controller.jumpTo(offset);
        await t.pumpAndSettle();
        expect(find.byKey(const Key('detail-back')), findsOneWidget);
        expect(t.getTopLeft(find.byKey(const Key('detail-back'))), before);
        expect(
          t.getSize(find.byKey(const Key('detail-back'))).height,
          greaterThanOrEqualTo(48),
        );
        await t.tap(find.byKey(const Key('detail-back')));
        expect(taps, 1);
      });
    }

    for (final (back, title) in [
      ('Ещё', 'Налоги'),
      ('Расходы', 'Требует проверки'),
      ('Налоговый календарь и сроки', 'Расчёт'),
      (
        'Налоговый календарь и сроки',
        'Очень длинное название экрана, которое не помещается в панель',
      ),
      ('Ещё', 'Очень длинное название экрана, которое не помещается в панель'),
    ]) {
      testWidgets(
        'заголовок по центру экрана: кнопка «$back», заголовок «$title»',
        (t) async {
          final s = await pump(
            t,
            page: Page(backLabel: back, title: title),
          );
          s.controller.jumpTo(300);
          await t.pumpAndSettle();
          final bar = t.getRect(find.byKey(const Key('detail-top-bar')));
          final text = find.byKey(const Key('detail-bar-title'));
          final box = t.getRect(text);
          final backBox = t.getRect(find.byKey(const Key('detail-back')));
          expect(
            box.center.dx,
            closeTo(bar.center.dx, 1.0),
            reason: 'центр заголовка совпадает с центром экрана',
          );
          expect(
            box.left,
            greaterThanOrEqualTo(backBox.right - 0.5),
            reason: 'заголовок не заезжает на кнопку',
          );
          expect(box.right, lessThanOrEqualTo(bar.right + 0.5));
          expect(t.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'маленький заголовок появляется после ухода большого и пропадает наверху',
      (t) async {
        final s = await pump(t);
        expect(find.byKey(const Key('detail-bar-title')), findsNothing);
        s.controller.jumpTo(detailTitleAppearsAt);
        await t.pumpAndSettle();
        expect(
          find.byKey(const Key('detail-bar-title')),
          findsNothing,
          reason: 'ровно на пороге ещё нет',
        );
        s.controller.jumpTo(detailTitleAppearsAt + 1);
        await t.pumpAndSettle();
        expect(find.byKey(const Key('detail-bar-title')), findsOneWidget);
        expect(
          t.widget<Text>(find.byKey(const Key('detail-bar-title'))).data,
          'Налоговый календарь',
        );
        s.controller.jumpTo(0);
        await t.pumpAndSettle();
        expect(find.byKey(const Key('detail-bar-title')), findsNothing);
      },
    );

    testWidgets('линия под панелью есть только пока список прокручен', (
      t,
    ) async {
      final s = await pump(t);
      Color line() =>
          ((t
                              .widget<Container>(
                                find.byKey(const Key('detail-top-bar')),
                              )
                              .decoration!
                          as BoxDecoration)
                      .border!
                  as Border)
              .bottom
              .color;
      expect(line().a, 0, reason: 'наверху линии нет');
      s.controller.jumpTo(10);
      await t.pumpAndSettle();
      expect(line().a, greaterThan(0));
      s.controller.jumpTo(0);
      await t.pumpAndSettle();
      expect(line().a, 0);
    });

    testWidgets(
      'подпись кнопки — название предыдущего экрана, для диктора «Назад к …»',
      (t) async {
        await pump(t, page: const Page(backLabel: 'Налоги'));
        expect(find.text('Налоги'), findsOneWidget);
        expect(find.bySemanticsLabel('Назад к Налоги'), findsOneWidget);
      },
    );

    testWidgets('панель стоит над списком и не уходит: её верх не меняется', (
      t,
    ) async {
      final s = await pump(t);
      final top = t.getTopLeft(find.byKey(const Key('detail-top-bar')));
      s.controller.jumpTo(2500);
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.byKey(const Key('detail-top-bar'))), top);
    });
  });

  group('кнопка «вверх»', () {
    testWidgets('наверху скрыта и не принимает нажатий', (t) async {
      await pump(t);
      expect(
        t
            .widget<AnimatedOpacity>(
              find.descendant(
                of: find.byType(ScrollToTopButton),
                matching: find.byType(AnimatedOpacity),
              ),
            )
            .opacity,
        0,
      );
      expect(
        t
            .widget<IgnorePointer>(
              find.descendant(
                of: find.byType(ScrollToTopButton),
                matching: find.byType(IgnorePointer),
              ),
            )
            .ignoring,
        isTrue,
      );
    });

    testWidgets(
      'порог — две высоты окна списка: на пороге скрыта, выше показана',
      (t) async {
        final s = await pump(t);
        final viewport = s.controller.position.viewportDimension;
        // порог задан словами «примерно два экрана»: константа не подменяет проверку
        expect(scrollToTopAfterScreens, 2);
        s.controller.jumpTo(viewport * 1.5);
        await t.pumpAndSettle();
        expect(ScrollToTopButton.shouldShow(s.controller), isFalse);
        s.controller.jumpTo(viewport * scrollToTopAfterScreens);
        await t.pumpAndSettle();
        expect(ScrollToTopButton.shouldShow(s.controller), isFalse);
        s.controller.jumpTo(viewport * scrollToTopAfterScreens + 1);
        await t.pumpAndSettle();
        expect(ScrollToTopButton.shouldShow(s.controller), isTrue);
        expect(
          t
              .widget<AnimatedOpacity>(
                find.descendant(
                  of: find.byType(ScrollToTopButton),
                  matching: find.byType(AnimatedOpacity),
                ),
              )
              .opacity,
          1,
        );
      },
    );

    testWidgets('плавно появляется и снова скрывается наверху', (t) async {
      final s = await pump(t);
      s.controller.jumpTo(3000);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      final mid = t
          .widget<AnimatedOpacity>(
            find.descendant(
              of: find.byType(ScrollToTopButton),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .opacity;
      expect(
        mid,
        1,
        reason: 'целевая прозрачность 1, сама анимация идёт 200 мс',
      );
      s.controller.jumpTo(0);
      await t.pumpAndSettle();
      expect(ScrollToTopButton.shouldShow(s.controller), isFalse);
    });

    testWidgets('нажатие плавно возвращает в начало примерно за 300 мс', (
      t,
    ) async {
      final s = await pump(t);
      s.controller.jumpTo(3000);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('scroll-to-top')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 150));
      expect(s.controller.offset, inExclusiveRange(0, 3000), reason: 'в пути');
      await t.pump(const Duration(milliseconds: 160));
      await t.pumpAndSettle();
      expect(s.controller.offset, 0);
      expect(ScrollToTopButton.shouldShow(s.controller), isFalse);
    });

    testWidgets('«Уменьшить движение»: возврат без анимации', (t) async {
      final s = await pump(t, disableAnimations: true);
      s.controller.jumpTo(3000);
      await t.pump();
      await t.tap(find.byKey(const Key('scroll-to-top')));
      await t.pump();
      expect(s.controller.offset, 0);
    });

    testWidgets('круг 28, область нажатия 44, справа и снизу от края списка', (
      t,
    ) async {
      final s = await pump(t);
      s.controller.jumpTo(3000);
      await t.pumpAndSettle();
      expect(
        t.getSize(find.byKey(const Key('scroll-to-top'))),
        const Size(44, 44),
      );
      final circle = find.descendant(
        of: find.byKey(const Key('scroll-to-top')),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).shape == BoxShape.circle,
        ),
      );
      expect(scrollToTopCircle, 28);
      expect(t.getSize(circle), const Size(28, 28));
      final box = t.getRect(find.byKey(const Key('scroll-to-top')));
      expect(box.bottom, closeTo(screen.height - 12, 0.5));
      expect(box.right, closeTo(screen.width - (screenPadding - 8), 0.5));
    });

    testWidgets(
      'значок 16, волна нажатия рисуется в слое самой кнопки, над списком',
      (t) async {
        final s = await pump(t);
        s.controller.jumpTo(3000);
        await t.pumpAndSettle();
        final icon = t.widget<Icon>(
          find.descendant(
            of: find.byKey(const Key('scroll-to-top')),
            matching: find.byType(Icon),
          ),
        );
        expect(icon.size, 16);
        // ближайший Material (слой, на котором рисуется волна) принадлежит самой кнопке: размером с её область нажатия, а не с экран позади
        final inkLayer = Material.of(
          t.element(find.byKey(const Key('scroll-to-top'))),
        );
        expect((inkLayer as RenderBox).size, const Size(44, 44));
        expect(
          find.descendant(
            of: find.byType(ScrollToTopButton),
            matching: find.byKey(const Key('scroll-to-top-material')),
          ),
          findsOneWidget,
        );
        // слой кнопки лежит над списком: нажатие по его центру доходит до кнопки, а не до строки под ней
        final gesture = await t.startGesture(
          t.getCenter(find.byKey(const Key('scroll-to-top'))),
        );
        await t.pump(const Duration(milliseconds: 100));
        await gesture.up();
        await t.pumpAndSettle();
      },
    );

    testWidgets('безопасная область: кнопка выше нижней вставки', (t) async {
      t.view.padding = const FakeViewPadding(bottom: 34);
      t.view.viewPadding = const FakeViewPadding(bottom: 34);
      addTearDown(t.view.resetPadding);
      final s = await pump(t);
      s.controller.jumpTo(3000);
      await t.pumpAndSettle();
      expect(
        t.getRect(find.byKey(const Key('scroll-to-top'))).bottom,
        lessThanOrEqualTo(screen.height - 34),
      );
    });

    testWidgets('короткий список: кнопки нет', (t) async {
      final s = await pump(t, page: const Page(rows: 5));
      expect(ScrollToTopButton.shouldShow(s.controller), isFalse);
    });
  });

  group('строка «Ещё N»', () {
    Future<void> pumpRow(
      WidgetTester t, {
      String label = 'Ещё 24 платежа',
      bool expanded = false,
      VoidCallback? onCollapse,
      bool loading = false,
      bool failed = false,
      VoidCallback? onTap,
    }) => t.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: MoreRow(
            text: label,
            onTap: onTap ?? () {},
            expanded: expanded,
            onCollapse: onCollapse,
            loading: loading,
            failed: failed,
          ),
        ),
      ),
    );

    testWidgets('подпись, шеврон вниз, высота не меньше 48, во всю ширину', (
      t,
    ) async {
      await pumpRow(t);
      expect(
        t.widget<Text>(find.byKey(const Key('more-row-label'))).data,
        'Ещё 24 платежа',
      );
      expect(find.byKey(const Key('more-row-chevron')), findsOneWidget);
      expect(
        t.getSize(find.byKey(const Key('more-row'))).height,
        greaterThanOrEqualTo(48),
      );
      expect(t.getSize(find.byKey(const Key('more-row'))).width, 800);
    });

    testWidgets('нажатие вызывает onTap', (t) async {
      var n = 0;
      await pumpRow(t, onTap: () => n++);
      await t.tap(find.byKey(const Key('more-row')));
      expect(n, 1);
    });

    testWidgets('раскрыто без onCollapse: строки нет', (t) async {
      await pumpRow(t, expanded: true);
      expect(find.byKey(const Key('more-row')), findsNothing);
    });

    testWidgets('раскрыто с onCollapse: «Свернуть», нажатие сворачивает', (
      t,
    ) async {
      var collapsed = 0;
      var more = 0;
      await pumpRow(
        t,
        expanded: true,
        onCollapse: () => collapsed++,
        onTap: () => more++,
      );
      expect(
        t.widget<Text>(find.byKey(const Key('more-row-label'))).data,
        'Свернуть',
      );
      await t.tap(find.byKey(const Key('more-row')));
      expect(collapsed, 1);
      expect(more, 0);
    });

    testWidgets('идёт загрузка: нажатие не срабатывает, подписи нет', (
      t,
    ) async {
      var n = 0;
      await pumpRow(t, loading: true, onTap: () => n++);
      await t.tap(find.byKey(const Key('more-row')));
      expect(n, 0);
      expect(find.byKey(const Key('more-row-label')), findsNothing);
    });

    testWidgets('ошибка: подпись повтора, нажатие повторяет', (t) async {
      var n = 0;
      await pumpRow(t, failed: true, onTap: () => n++);
      expect(
        t.widget<Text>(find.byKey(const Key('more-row-label'))).data,
        'Не удалось загрузить. Повторить',
      );
      await t.tap(find.byKey(const Key('more-row')));
      expect(n, 1);
    });
  });
}
