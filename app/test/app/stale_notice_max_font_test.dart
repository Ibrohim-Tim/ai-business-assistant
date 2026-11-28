import 'package:app/app/stale_data_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import '../support/clock_fixture.dart';
import '../support/roboto.dart';
import 'shell_test.dart' show openTab, pumpShell;

// Максимальный шрифт (3,12): плашка устаревших данных не крупнее 1,6 от базового, поэтому на «Обзоре» и «Сроках» вместе с ней на
// первом экране помещается начало первой карточки (слой 1 при максимуме шрифта искал карточку без прокрутки и не находил её, потому
// что плашка без предела занимала почти весь экран).

const double maxIosScale = 3.1176;
final Finder notice = find.byKey(const Key('stale-notice'));

void main() {
  setUpAll(loadRoboto);

  for (final (width, height) in [(360.0, 780.0), (402.0, 874.0)]) {
    for (final tab in ['Обзор', 'Сроки']) {
      testWidgets(
        '$tab, ширина $width, шрифт ×3,12: плашка занимает меньше трети экрана, начало первой карточки видно без прокрутки (до ~половины экрана)',
        (tester) async {
          await pumpShell(
            tester,
            size: Size(width, height),
            textScale: maxIosScale,
            clock: clockDaysAfterFixtureData(10),
          );
          if (tab != 'Обзор') await openTab(tester, tab);
          expect(notice, findsOneWidget);
          final box = tester.getRect(notice);
          expect(
            box.height,
            lessThan(height / 3),
            reason: 'плашка ${box.height.toStringAsFixed(0)} pt из $height',
          );
          // текст плашки не крупнее 1,6 от базового: шрифт 15 pt растёт максимум до 24
          final text = tester.renderObject<RenderParagraph>(
            find.descendant(of: notice, matching: find.byType(RichText)).last,
          );
          expect(
            text.textScaler.scale(15),
            lessThanOrEqualTo(15 * staleNoticeMaxTextScale + 0.01),
          );
          // следующая карточка начинается в верхней половине экрана и не обрезана снизу по началу
          final card = tab == 'Обзор'
              ? find.byKey(const Key('insight-card'))
              : find.byWidgetPredicate(
                  (w) =>
                      w.key is ValueKey<String> &&
                      (w.key! as ValueKey<String>).value.startsWith(
                        'deadline-',
                      ) &&
                      !(w.key! as ValueKey<String>).value.contains('skeleton'),
                );
          expect(
            card,
            findsWidgets,
            reason: 'первая карточка построена без прокрутки',
          );
          final top = tester.getTopLeft(card.first).dy;
          expect(
            top,
            greaterThan(box.bottom - 0.5),
            reason: 'карточка ниже плашки',
          );
          // на «Обзоре» над карточкой инсайта стоит ещё карточка компании (шапка и скелетон/плитки): предел 62%
          final limit = tab == 'Обзор' ? 0.62 : 0.55;
          expect(
            top,
            lessThan(height * limit),
            reason:
                'карточка начинается не ниже ~половины экрана (до ${(limit * 100).round()}%), а не за краем',
          );
        },
      );
    }
  }

  testWidgets(
    'без предела плашка была бы выше: на ×3,12 она ниже, чем при ×1,6 нет (предел действует)',
    (tester) async {
      await pumpShell(
        tester,
        textScale: 1.6,
        clock: clockDaysAfterFixtureData(10),
      );
      final at16 = tester.getSize(notice).height;
      await pumpShell(
        tester,
        textScale: maxIosScale,
        clock: clockDaysAfterFixtureData(10),
      );
      final atMax = tester.getSize(notice).height;
      expect(atMax, closeTo(at16, 1.0), reason: 'выше 1,6 плашка не растёт');
    },
  );
}
