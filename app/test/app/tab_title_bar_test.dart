import 'package:app/app/tab_title_bar.dart';
import 'package:app/app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/chat_fixture.dart';
import '../support/roboto.dart';
import 'shell_test.dart' show openTab, pumpShell;

// Компактная панель с названием на пяти главных вкладках: одна на все, появляется, когда крупный заголовок ушёл за верхний край,
// определяется положением прокрутки, стоит по центру экрана.

const Size screen = Size(402, 874);

final Finder bar = find.byKey(const Key('tab-title-bar'));
final Finder barText = find.byKey(const Key('tab-title-bar-text'));

/// Вкладка и название, которое должна показать панель.
const tabs = <(String, String)>[
  ('Обзор', 'Обзор'),
  ('Графики', 'Графики'),
  ('ИИ', 'Спросить у ИИ'),
  ('Сроки', 'Сроки'),
  ('Ещё', 'Ещё'),
];

/// Прокручивает список вкладки до [offset] точно (а не жестом: ход жеста зависит от трения).
Future<void> scrollTabTo(WidgetTester t, double offset) async {
  final list = find.byType(Scrollable).hitTestable();
  final position = t.state<ScrollableState>(list.first).position;
  position.jumpTo(offset);
  await t.pump();
}

void main() {
  setUpAll(loadRoboto);

  group('непрозрачность по прокрутке', () {
    test('до порога нет, с конца проступания полная, между линейно', () {
      expect(tabTitleOpacityAt(0), 0);
      expect(tabTitleOpacityAt(-80), 0, reason: 'оттягивание вниз на iOS');
      expect(tabTitleOpacityAt(tabTitleFadeStart), 0);
      expect(tabTitleOpacityAt(tabTitleFadeStart + 1), greaterThan(0));
      expect(
        tabTitleOpacityAt((tabTitleFadeStart + tabTitleFadeEnd) / 2),
        closeTo(0.5, 1e-9),
      );
      expect(tabTitleOpacityAt(tabTitleFadeEnd), 1);
      expect(tabTitleOpacityAt(5000), 1);
    });

    test('панель проступает после ухода крупного заголовка, не раньше', () {
      // заголовок: отступ 20 и высота около 34 pt, к 54 pt он уже за краем
      expect(tabTitleFadeStart, lessThan(54));
      expect(tabTitleFadeEnd, lessThanOrEqualTo(54));
      expect(tabTitleFadeStart, greaterThan(0));
    });
  });

  for (final (tab, title) in tabs) {
    group('вкладка «$tab»', () {
      testWidgets('вверху панели нет, после порога она показывает «$title»', (
        t,
      ) async {
        await pumpShell(t, chat: ChatFixture(), size: screen);
        if (tab != 'Обзор') await openTab(t, tab);
        expect(bar, findsNothing, reason: 'у верхнего края панели нет');

        await scrollTabTo(t, tabTitleFadeStart);
        expect(bar, findsNothing, reason: 'на самом пороге ещё нет');

        await scrollTabTo(t, tabTitleFadeEnd + 40);
        expect(bar, findsOneWidget);
        expect(t.widget<Text>(barText).data, title);
        expect(
          t
              .widget<Opacity>(
                find.ancestor(of: bar, matching: find.byType(Opacity)).first,
              )
              .opacity,
          1,
        );

        await scrollTabTo(t, 0);
        expect(bar, findsNothing, reason: 'вернулись наверх: панель ушла');
      });

      testWidgets(
        'панель по центру экрана и у верхнего края безопасной области',
        (t) async {
          await pumpShell(
            t,
            chat: ChatFixture(),
            size: screen,
            insets: const FakeViewPadding(top: 47, bottom: 34),
          );
          if (tab != 'Обзор') await openTab(t, tab);
          await scrollTabTo(t, tabTitleFadeEnd + 40);
          final r = t.getRect(bar);
          expect(r.top, 47, reason: 'под безопасной областью, не под часами');
          expect(r.height, 44, reason: "высота по макету, не по константе");
          expect(r.width, screen.width);
          expect(t.getCenter(barText).dx, closeTo(screen.width / 2, 0.5));
        },
      );

      testWidgets(
        'панель не принимает нажатия: список под ней прокручивается',
        (t) async {
          await pumpShell(t, chat: ChatFixture(), size: screen);
          if (tab != 'Обзор') await openTab(t, tab);
          await scrollTabTo(t, tabTitleFadeEnd + 40);
          final ignoring = t
              .widgetList<IgnorePointer>(
                find.ancestor(of: bar, matching: find.byType(IgnorePointer)),
              )
              .map((w) => w.ignoring);
          expect(ignoring, contains(true));
        },
      );
    });
  }

  group(
    'содержимое стало короче экрана: позиция прокрутки сброшена без жеста',
    () {
      // Контроллер не сообщает слушателям о сбросе позиции при смене размеров (correctPixels молчит), поэтому панель обязана
      // пересчитываться по уведомлению о смене размеров прокрутки, а не только по контроллеру.
      testWidgets(
        'чат: после ответа лента короче экрана, панели нет (offset 137 до, 0 после)',
        (t) async {
          await pumpShell(t, chat: ChatFixture(), size: const Size(402, 760));
          await openTab(t, 'ИИ');
          await t.pumpAndSettle();
          final feed = find.descendant(
            of: find.byKey(const Key('chat-screen')),
            matching: find.byType(Scrollable),
          );
          final position = t.state<ScrollableState>(feed.first).position;
          position.jumpTo(position.maxScrollExtent);
          await t.pumpAndSettle();
          expect(
            position.pixels,
            137,
            reason: 'до ответа лента прокручена до конца',
          );
          expect(bar, findsOneWidget, reason: 'до ответа панель показана');

          await t.tap(find.text('Сколько на счетах?').first);
          await t.pumpAndSettle();
          expect(
            position.pixels,
            0,
            reason: 'ответ короче экрана: позиция сброшена',
          );
          expect(position.maxScrollExtent, 0);
          expect(bar, findsNothing, reason: 'у верхнего края панели нет');
        },
      );

      for (final (name, from, to) in const [
        ('после сжатия одна строка', 400.0, 1),
        ('после сжатия три строки', 400.0, 3),
      ]) {
        testWidgets('общая панель: $name', (t) async {
          final controller = ScrollController();
          addTearDown(controller.dispose);
          late StateSetter set;
          var rows = 40;
          await t.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(),
              home: StatefulBuilder(
                builder: (context, setState) {
                  set = setState;
                  return TabTitleOverlay(
                    title: 'Название',
                    controller: controller,
                    child: ListView(
                      controller: controller,
                      children: [
                        for (var i = 0; i < rows; i++)
                          const SizedBox(height: 50, child: Text('строка')),
                      ],
                    ),
                  );
                },
              ),
            ),
          );
          controller.jumpTo(from);
          await t.pump();
          expect(bar, findsOneWidget);
          set(() => rows = to);
          await t.pumpAndSettle();
          expect(controller.offset, 0);
          expect(
            bar,
            findsNothing,
            reason: 'содержимое короче экрана: панели нет',
          );
        });
      }
    },
  );

  testWidgets('панель между порогами проступает частично', (t) async {
    await pumpShell(t, chat: ChatFixture(), size: screen);
    await scrollTabTo(t, (tabTitleFadeStart + tabTitleFadeEnd) / 2);
    final o = t
        .widget<Opacity>(
          find.ancestor(of: bar, matching: find.byType(Opacity)).first,
        )
        .opacity;
    expect(o, closeTo(0.5, 0.01));
  });

  testWidgets('в тёмной теме цвет фона панели равен фону экрана', (t) async {
    await pumpShell(t, chat: ChatFixture(), size: screen);
    await scrollTabTo(t, 200);
    final box = t.widget<Container>(bar);
    final context = t.element(bar);
    expect(
      (box.decoration! as BoxDecoration).color,
      context.palette.background,
    );
  });
}
