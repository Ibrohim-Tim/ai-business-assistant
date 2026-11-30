import 'dart:ui' as ui;

import 'package:app/app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/chat_fixture.dart';
import '../../../support/roboto.dart';

// Нижний край ленты чата (слой 5, «ИИ», масштаб 1.0, пустой чат на 402 × 874 с вырезом и жестом «домой»): заголовок последней группы
// «Сроки» стоит у самого края ленты, над панелью ввода. Слой 5 упал на нём («Сроки», найдено 1.16 в светлой и 1.22 в тёмной теме).
//
// Причина, доказанная ниже по дереву семантики и прямоугольникам: заголовок НЕ вне окна, НЕ перекрыт и НЕ прозрачен: его узел виден,
// текст внутри ленты, под ним ничего нет. Проверка контраста Flutter берёт окно вокруг текста с запасом 4 pt и считает самый частый
// светлый и самый частый тёмный цвет в нём; у края ленты в окно попадала линия (и заливка) панели ввода и перебивала цвет текста.
// Правка в приложении: панель ввода цвета экрана и без линии сверху, заливка поля лежит под самим полем.

const double _top = 62;
const double _bottom = 34;
const double _ratio = 3;

Rect globalRect(SemanticsNode node) {
  var rect = node.rect;
  SemanticsNode? current = node;
  while (current != null) {
    final t = current.transform;
    if (t != null) rect = MatrixUtils.transformRect(t, rect);
    current = current.parent;
  }
  // корень дерева семантики в физических пикселях: к логическим, как у прямоугольников виджетов
  return Rect.fromLTRB(
    rect.left / _ratio,
    rect.top / _ratio,
    rect.right / _ratio,
    rect.bottom / _ratio,
  );
}

Future<void> pumpChatTab(
  WidgetTester tester,
  Brightness brightness, {
  double height = 874,
}) async {
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  await pumpShell(
    tester,
    size: Size(402, height),
    devicePixelRatio: _ratio,
    insets: const FakeViewPadding(top: _top * _ratio, bottom: _bottom * _ratio),
    chat: ChatFixture(),
  );
  await openTab(tester, 'ИИ');
  await tester.pumpAndSettle();
}

Rect listViewport(WidgetTester tester) => tester.getRect(
  find
      .descendant(
        of: find.byKey(const Key('chat-screen')),
        matching: find.byType(Scrollable),
      )
      .first,
);

/// Гистограмма цветов окна [window] (логические пиксели) отрисованного экрана.
Future<Map<int, int>> histogram(WidgetTester tester, Rect window) async {
  final result = <int, int>{};
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byType(RepaintBoundary).first,
    );
    final image = await boundary.toImage(pixelRatio: _ratio);
    final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    for (
      var y = (window.top * _ratio).floor();
      y < (window.bottom * _ratio).ceil();
      y++
    ) {
      for (
        var x = (window.left * _ratio).floor();
        x < (window.right * _ratio).ceil();
        x++
      ) {
        final o = (y * image.width + x) * 4;
        final c =
            (data.getUint8(o) << 16) |
            (data.getUint8(o + 1) << 8) |
            data.getUint8(o + 2);
        result[c] = (result[c] ?? 0) + 1;
      }
    }
  });
  return result;
}

void main() {
  setUpAll(loadRoboto);

  for (final brightness in Brightness.values) {
    final p = AppPalette.of(brightness);
    group('пустой чат на 402 × 874, масштаб 1.0, ${brightness.name}', () {
      testWidgets(
        '«Сроки»: узел виден, не скрыт, внутри окна ленты; текст не перекрыт',
        (tester) async {
          final handle = tester.ensureSemantics();
          await pumpChatTab(tester, brightness);
          final viewport = listViewport(tester);
          final title = find.text('Сроки').first;
          final node = tester.getSemantics(title);
          expect(node.flagsCollection.isHidden, isFalse);
          final nodeRect = globalRect(node);
          expect(viewport.top, _top, reason: 'лента начинается под вырезом');
          expect(nodeRect.top, greaterThanOrEqualTo(viewport.top));
          expect(
            nodeRect.bottom,
            lessThanOrEqualTo(viewport.bottom + 0.5),
            reason: 'узел обрезан лентой, а не торчит за неё',
          );
          expect(nodeRect.width, greaterThan(0));
          final text = tester.getRect(title);
          expect(
            viewport.contains(text.topLeft) &&
                viewport.contains(text.bottomRight),
            isTrue,
            reason: 'текст заголовка целиком внутри ленты: $text в $viewport',
          );
          // не перекрыт: в центре текста нажатие попадает в сам заголовок, а не в панель ввода или другой слой
          expect(find.text('Сроки').hitTestable(), findsWidgets);
          expect(
            find.byWidget(tester.widget(title)).hitTestable(),
            findsOneWidget,
          );
          handle.dispose();
        },
      );

      testWidgets(
        'в дереве чтения нет узлов вне видимой части: каждый узел чата пересекает экран и не помечен скрытым',
        (tester) async {
          final handle = tester.ensureSemantics();
          await pumpChatTab(tester, brightness);
          final viewport = listViewport(tester);
          final screen = Rect.fromLTWH(0, 0, 402, 874);
          var inList = 0;
          var hidden = 0;
          for (final node
              in tester.semantics.simulatedAccessibilityTraversal()) {
            if (node.label.isEmpty) {
              continue;
            }
            final rect = globalRect(node);
            if (node.flagsCollection.isHidden) {
              // скрытый узел (VoiceOver его не читает) может быть только за краем ленты, а не в её видимой части
              hidden++;
              expect(
                rect.top,
                greaterThanOrEqualTo(viewport.bottom - 0.5),
                reason:
                    'скрытый узел «${node.label}» стоит в видимой части: $rect',
              );
              continue;
            }
            // читаемый узел виден: пересекает экран, а узел ленты лежит внутри окна ленты
            expect(
              rect.overlaps(screen),
              isTrue,
              reason: '«${node.label}» вне экрана: $rect',
            );
            if (rect.top >= viewport.top &&
                rect.bottom <= viewport.bottom + 0.5) {
              inList++;
            }
            if (rect.top < viewport.bottom && rect.bottom > viewport.top) {
              expect(
                rect.bottom,
                lessThanOrEqualTo(viewport.bottom + 0.5),
                reason: '«${node.label}» заходит под ленту',
              );
            }
          }
          expect(
            hidden,
            greaterThan(0),
            reason:
                'чипы последней группы за краем ленты скрыты, а не читаются',
          );
          expect(
            inList,
            greaterThan(8),
            reason: 'в ленте читаются заголовок, приветствие, группы и чипы',
          );
          handle.dispose();
        },
      );

      testWidgets(
        'панель ввода цвета экрана и без линии сверху; заливка поля карточкой под самим полем',
        (tester) async {
          await pumpChatTab(tester, brightness);
          final bar = tester.widget<Container>(
            find.byKey(const Key('chat-input-bar')),
          );
          final deco = bar.decoration! as BoxDecoration;
          expect(deco.color, p.background);
          expect(deco.border, isNull);
          final field = find
              .ancestor(
                of: find.byKey(const Key('chat-input')),
                matching: find.byType(DecoratedBox),
              )
              .first;
          expect(
            (tester.widget<DecoratedBox>(field).decoration as BoxDecoration)
                .color,
            p.card,
          );
        },
      );

      testWidgets(
        'у «Сроки» в окне проверки контраста (±4 pt) нет ни цвета панели, ни линии, ни рамки поля: только фон и текст',
        (tester) async {
          // 872: заголовок на 2 pt ближе к краю, чем на 874; окно проверки доходит до панели ввода
          await pumpChatTab(tester, brightness, height: 872);
          final window = tester.getRect(find.text('Сроки').first).inflate(4);
          final colors = await histogram(tester, window);
          final foreign = {
            p.card.toARGB32() & 0xFFFFFF,
            p.cardBorder.toARGB32() & 0xFFFFFF,
            p.fieldBorder.toARGB32() & 0xFFFFFF,
          };
          // цвет фона экрана есть, чужих цветов (карточка, линия, рамка поля) нет — кроме случая, когда карточка совпала бы с фоном
          expect(
            colors.keys.contains(p.background.toARGB32() & 0xFFFFFF),
            isTrue,
          );
          for (final c in foreign) {
            if (c == (p.background.toARGB32() & 0xFFFFFF)) {
              continue;
            }
            expect(
              colors.containsKey(c),
              isFalse,
              reason: '#${c.toRadixString(16)} в окне вокруг «Сроки»',
            );
          }
        },
      );

      testWidgets(
        'проверка контраста текста Flutter (пикселями): проходит на 874 и на соседних высотах',
        (tester) async {
          final handle = tester.ensureSemantics();
          // пустой чат у края ленты: высоты вокруг 874 двигают заголовок «Сроки» относительно края на несколько pt
          for (final h in [868.0, 870.0, 872.0, 874.0, 876.0, 878.0, 880.0]) {
            await pumpChatTab(tester, brightness, height: h);
            await expectLater(
              tester,
              meetsGuideline(textContrastGuideline),
              reason: 'высота $h',
            );
          }
          handle.dispose();
        },
      );
    });
  }
}
