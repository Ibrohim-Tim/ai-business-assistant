import 'dart:ui' as ui;

import 'package:app/app/theme.dart';
import 'package:app/features/chat/domain/chat_chips.dart' show chatChipGroups;
import 'package:app/features/chat/ui/chat_screen.dart'
    show chatGroupSemanticsId;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/chat_fixture.dart';
import '../../../support/roboto.dart';
import '../../../support/wcag.dart';
import '../../../../integration_test/support/chat_group_contrast.dart';
import '../../../../integration_test/support/nav_contrast.dart'
    show textContrastExceptNavTabs;

// Нижний край ленты чата (слой 5, «ИИ», масштаб 1.0, пустой чат на 402 × 874 с вырезом и жестом «домой»): заголовок последней группы
// «Сроки» стоит у самого края ленты, над панелью ввода. Слой 5 упал на нём («Сроки», найдено 1.16 в светлой и 1.22 в тёмной теме).
//
// Что доказано ниже. (1) Заголовок виден: узел не скрыт, текст внутри ленты, под ним ничего нет (дерево семантики и прямоугольники).
// (2) Чужих цветов в окне проверки нет: каждый пиксель окна вокруг каждого заголовка лежит на отрезке между фоном и цветом текста
// (то есть это фон, сам текст или сглаженный пиксель текста), панель ввода, линия и чипы в окно не попадают. (3) Цвета из журнала
// слоя 5 (#e5e5e2 и #1c272b) — сглаженный пиксель того же текста с одним и тем же коэффициентом 0.109 в обеих темах, а числа 1.16
// и 1.22 — контраст фона с этим пикселем, ровно как их считает проверка Flutter. (4) Настоящий контраст заголовка с фоном 5.6:1
// и выше, его считает `checkChatGroupContrast` по цветам. Вывод: ложное срабатывание пиксельной проверки (окно — вся строка
// заголовка, текст занимает ~1% окна, и самым частым «тёмным» цветом может оказаться сглаженный пиксель), а не дефект экрана.
// Поэтому слой 5 считает эти заголовки по цветам и геометрии (`integration_test/support/chat_group_contrast.dart`).
// Панель ввода цвета экрана и без линии (правка 2026-11-30) причиной не была: цвета в журнале те же до и после неё.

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
  double scale = 1.0,
  ChatFixture? chat,
}) async {
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  await pumpShell(
    tester,
    size: Size(402, height),
    devicePixelRatio: _ratio,
    textScale: scale,
    insets: const FakeViewPadding(top: _top * _ratio, bottom: _bottom * _ratio),
    chat: chat ?? ChatFixture(),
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

/// Коэффициент смеси [ink] поверх [bg], если цвет [rgb] лежит на отрезке между ними (допуск 2 уровня на канал); иначе null.
double? blendAlpha(Color bg, Color ink, int rgb) {
  final b = [bg.r, bg.g, bg.b].map((v) => (v * 255).round()).toList();
  final k = [ink.r, ink.g, ink.b].map((v) => (v * 255).round()).toList();
  final c = [(rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF];
  var best = 0;
  for (var i = 1; i < 3; i++) {
    if ((k[i] - b[i]).abs() > (k[best] - b[best]).abs()) best = i;
  }
  final a = (c[best] - b[best]) / (k[best] - b[best]);
  if (a < -0.01 || a > 1.01) return null;
  for (var i = 0; i < 3; i++) {
    if ((b[i] + a * (k[i] - b[i]) - c[i]).abs() > 2) return null;
  }
  return a;
}

/// Контраст так, как его считает `MinimumTextContrastGuideline` Flutter (`_ContrastReport`): цвета делятся по средней светлоте HSL
/// на две половины, в каждой берётся самый частый. Копия алгоритма из flutter_test, чтобы показать, от чего зависит вердикт.
double flutterContrast(Map<int, int> histogram) {
  Color of(int rgb) => Color(0xFF000000 | rgb);
  var total = 0.0;
  var count = 0;
  histogram.forEach((rgb, n) {
    total += HSLColor.fromColor(of(rgb)).lightness * n;
    count += n;
  });
  final average = total / count;
  MapEntry<int, int>? light;
  MapEntry<int, int>? dark;
  for (final e in histogram.entries) {
    final lightness = HSLColor.fromColor(of(e.key)).lightness;
    if (lightness <= average) {
      if (e.value > (dark?.value ?? 0)) dark = e;
    } else if (e.value > (light?.value ?? 0)) {
      light = e;
    }
  }
  final l = of((light ?? dark!).key).computeLuminance();
  final d = of((dark ?? light!).key).computeLuminance();
  return (l + 0.05) / (d + 0.05);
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
        'окно проверки вокруг каждого заголовка группы (±4 pt): только фон, текст и сглаженные пиксели текста, чужих цветов нет',
        (tester) async {
          // 872 и 874: заголовок «Сроки» лежит у самого края ленты, окно проверки доходит до панели ввода
          for (final h in [872.0, 874.0]) {
            await pumpChatTab(tester, brightness, height: h);
            for (final group in chatChipGroups) {
              final title = find.byKey(ValueKey('chat-group-${group.title}'));
              final window = tester.getRect(title).inflate(4);
              final colors = await histogram(tester, window);
              final total = colors.values.reduce((a, b) => a + b);
              final bg = p.background.toARGB32() & 0xFFFFFF;
              expect(
                colors[bg]! / total,
                greaterThan(0.9),
                reason: '«${group.title}»: окно в основном фон',
              );
              for (final c in colors.keys) {
                expect(
                  blendAlpha(p.background, p.textSecondary, c),
                  isNotNull,
                  reason:
                      'высота $h, «${group.title}»: #${c.toRadixString(16)} не смесь фона и цвета текста (чужой цвет в окне)',
                );
              }
            }
          }
        },
      );

      test('цвета из журнала слоя 5 — сглаженный пиксель текста заголовка (коэффициент 0.109), а 1.16 и 1.22 — контраст фона с ним', () {
        final faint = brightness == Brightness.light ? 0xE5E5E2 : 0x1C272B;
        final reported = brightness == Brightness.light ? 1.16 : 1.22;
        final alpha = blendAlpha(p.background, p.textSecondary, faint);
        expect(alpha, isNotNull, reason: 'лежит на отрезке фон — текст');
        expect(alpha, closeTo(0.109, 0.006));
        expect(
          wcagContrast(p.background, Color(0xFF000000 | faint)),
          closeTo(reported, 0.005),
          reason: 'число из журнала слоя 5',
        );
        // этих цветов нет ни в одной палитре: это не заливка и не линия соседнего виджета
        for (final q in [AppPalette.light, AppPalette.dark]) {
          final own = {
            q.background,
            q.card,
            q.cardBorder,
            q.fieldBorder,
            q.note,
            q.accentTint,
            q.disabledButton,
            q.text,
            q.textSecondary,
            q.hint,
          }.map((c) => c.toARGB32() & 0xFFFFFF);
          expect(own, isNot(contains(faint)));
        }
      });

      test('как проверка Flutter приходит к такому числу: тот же фон и те же цвета, меняется только число пикселей', () {
        final ink = p.textSecondary.toARGB32() & 0xFFFFFF;
        final bg = p.background.toARGB32() & 0xFFFFFF;
        final faint = brightness == Brightness.light ? 0xE5E5E2 : 0x1C272B;
        // окно 376 × 27 pt: около 98% фон; полностью закрашенных пикселей текста меньше, чем сглаженных одного оттенка
        final weak = flutterContrast({bg: 9900, ink: 30, faint: 45});
        expect(
          weak,
          closeTo(brightness == Brightness.light ? 1.16 : 1.22, 0.01),
          reason: 'вердикт пиксельной проверки, когда сглаженных больше',
        );
        final strong = flutterContrast({bg: 9900, ink: 43, faint: 12});
        expect(
          strong,
          greaterThan(4.5),
          reason: 'те же цвета, пикселей текста больше',
        );
        // настоящий контраст не менялся
        expect(
          wcagContrast(p.textSecondary, p.background),
          greaterThanOrEqualTo(5.5),
        );
      });

      testWidgets(
        'расчёт по цветам и геометрии: четыре заголовка, у каждого контраст к фону экрана не меньше 4.5, узлы с идентификатором',
        (tester) async {
          final handle = tester.ensureSemantics();
          await pumpChatTab(tester, brightness);
          final r = checkChatGroupContrast(
            tester,
            atLeast: chatChipGroups.length,
          );
          expect(r.problems, isEmpty);
          expect(r.titles, chatChipGroups.length);
          expect(r.ratios.keys.toList(), [
            for (final g in chatChipGroups) g.title,
          ]);
          for (final ratio in r.ratios.values) {
            expect(
              ratio,
              closeTo(wcagContrast(p.textSecondary, p.background), 0.001),
            );
          }
          final node = tester.getSemantics(find.text('Сроки').first);
          expect(node.getSemanticsData().identifier, chatGroupSemanticsId);
          expect(node.getSemanticsData().flagsCollection.isHeader, isTrue);
          handle.dispose();
        },
      );

      testWidgets(
        'слой 5: проверка текста слоя (пиксели, кроме подписей вкладок, графиков и заголовков групп) проходит на соседних высотах',
        (tester) async {
          final handle = tester.ensureSemantics();
          for (final h in [868.0, 870.0, 872.0, 874.0, 876.0, 878.0, 880.0]) {
            await pumpChatTab(tester, brightness, height: h);
            await expectLater(
              tester,
              meetsGuideline(textContrastExceptNavTabs),
              reason: 'высота $h',
            );
          }
          handle.dispose();
        },
      );
    });
  }
}
