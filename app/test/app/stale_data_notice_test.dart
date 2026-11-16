import 'dart:convert';

import 'package:app/app/stale_data_notice.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/clock_fixture.dart';
import '../support/layout_checks.dart';
import '../support/roboto.dart';
import '../support/word_checks.dart';

// Плашка «Данные могли устареть»: текст до байта, показ по порогу, чтение одним блоком, перенос на максимальном шрифте.

const double maxIosScale = 3.1176;
final CalendarDate dataDate = CalendarDate(2026, 9, 29);

/// Текст, записанный отдельно от кода: неразрывный пробел (U+00A0) внутри «29 сентября», обычный пробел перед годом,
/// кириллическая «С» (U+0421) в «1\u0421».
const String expectedText =
    'Данные на 29\u00A0сентября 2026. Они могли устареть: проверьте, что учёт в 1\u0421 обновлён.';

Future<void> pumpNotice(
  WidgetTester tester, {
  CalendarDate? asOf,
  AppClock? clock,
  double width = 402,
  double textScale = 1.0,
  double bottomGap = 0,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    RepositoryProvider<AppClock>.value(
      value: clock ?? clockDaysAfterFixtureData(10),
      child: MaterialApp(
        theme: buildAppTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: Column(
            children: [
              StaleDataNotice(asOf: asOf ?? dataDate, bottomGap: bottomGap),
              const SizedBox(key: Key('below'), height: 10),
            ],
          ),
        ),
      ),
    ),
  );
}

Finder get notice => find.byKey(const Key('stale-notice'));

void main() {
  setUpAll(loadRoboto);

  group('текст', () {
    test('staleDataText: точный текст из задачи', () {
      expect(staleDataText(dataDate), expectedText);
    });

    test('байты: U+00A0 внутри «29 сентября», обычный пробел перед годом, кириллическая «С»', () {
      final text = staleDataText(dataDate);
      expect(text.contains('29\u00A0сентября 2026'), isTrue);
      expect(
        text.contains('сентября\u00A02026'),
        isFalse,
        reason: 'перед годом обычный пробел',
      );
      expect(
        text.contains('на\u00A029'),
        isFalse,
        reason: 'перед числом обычный пробел',
      );
      final bytes = utf8.encode(text);
      // «29» + c2 a0 + «с…»: '2','9',0xC2,0xA0,0xD1,0x81
      expect(_contains(bytes, [0x32, 0x39, 0xC2, 0xA0, 0xD1, 0x81]), isTrue);
      // «1» + кириллическая «С» (d0 a1), не латинская «C» (0x43)
      expect(_contains(bytes, [0x31, 0xD0, 0xA1]), isTrue);
      expect(_contains(bytes, [0x31, 0x43]), isFalse);
    });

    test('другая дата подставляется в текст', () {
      expect(
        staleDataText(CalendarDate(2027, 1, 5)),
        'Данные на 5\u00A0января 2027. Они могли устареть: проверьте, что учёт в 1\u0421 обновлён.',
      );
    });
  });

  group('показ по порогу', () {
    testWidgets('старше трёх суток — плашка с текстом', (tester) async {
      await pumpNotice(tester, clock: clockDaysAfterFixtureData(4));
      expect(notice, findsOneWidget);
      expect(find.text(expectedText), findsOneWidget);
    });

    testWidgets('ровно три суток — плашки нет', (tester) async {
      await pumpNotice(tester, clock: clockDaysAfterFixtureData(3));
      expect(notice, findsNothing);
      expect(find.textContaining('Данные на'), findsNothing);
    });

    testWidgets('два суток и свежие данные — плашки нет', (tester) async {
      await pumpNotice(tester, clock: clockDaysAfterFixtureData(2));
      expect(notice, findsNothing);
      await pumpNotice(tester, clock: clockDaysAfterFixtureData(0));
      expect(notice, findsNothing);
    });

    testWidgets('дата в будущем — не устарела: плашки нет', (tester) async {
      await pumpNotice(tester, clock: clockDaysAfterFixtureData(-5));
      expect(notice, findsNothing);
    });

    testWidgets('даты нет — плашки нет, места она не занимает и ошибки нет', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(402, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        RepositoryProvider<AppClock>.value(
          value: clockDaysAfterFixtureData(30),
          child: MaterialApp(
            theme: buildAppTheme(),
            home: const Scaffold(
              body: Column(
                children: [
                  StaleDataNotice(asOf: null, bottomGap: 12),
                  SizedBox(key: Key('below'), height: 10),
                ],
              ),
            ),
          ),
        ),
      );
      expect(notice, findsNothing);
      expect(tester.takeException(), isNull);
      expect(tester.getTopLeft(find.byKey(const Key('below'))).dy, 0);
    });

    testWidgets('отступ под плашкой есть, только пока она показана', (
      tester,
    ) async {
      await pumpNotice(
        tester,
        clock: clockDaysAfterFixtureData(10),
        bottomGap: 12,
      );
      expect(
        tester.getTopLeft(find.byKey(const Key('below'))).dy,
        closeTo(tester.getBottomLeft(notice).dy + 12, 0.5),
      );
      await pumpNotice(
        tester,
        clock: clockDaysAfterFixtureData(1),
        bottomGap: 12,
      );
      expect(tester.getTopLeft(find.byKey(const Key('below'))).dy, 0);
    });

    testWidgets('граница суток по Москве: 23:59:59 и 00:00:00', (tester) async {
      // 2 октября 2026 23:59:59 МСК — ровно 3 суток после 29 сентября; через секунду — уже 3 октября, 4 суток
      await pumpNotice(
        tester,
        clock: AppClock(() => DateTime.utc(2026, 10, 2, 20, 59, 59)),
      );
      expect(notice, findsNothing);
      await pumpNotice(
        tester,
        clock: AppClock(() => DateTime.utc(2026, 10, 2, 21, 0, 0)),
      );
      expect(notice, findsOneWidget);
    });
  });

  group('вид и чтение', () {
    testWidgets('значок и текст вместе: цвет не единственный признак', (
      tester,
    ) async {
      await pumpNotice(tester);
      expect(
        find.descendant(
          of: notice,
          matching: find.byIcon(Icons.schedule_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: notice, matching: find.text(expectedText)),
        findsOneWidget,
      );
      final decoration =
          (tester.widget<Container>(notice).decoration! as BoxDecoration);
      expect(decoration.color, AppColors.alertBackground);
    });

    testWidgets(
      'VoiceOver читает плашку одним блоком; значок из семантики исключён',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpNotice(tester);
        final data = tester.getSemantics(notice).getSemanticsData();
        expect(data.label, expectedText);
        expect(find.bySemanticsLabel(expectedText), findsOneWidget);
        expect(
          find.ancestor(
            of: find.byIcon(Icons.schedule_rounded),
            matching: find.byType(ExcludeSemantics),
          ),
          findsWidgets,
        );
        // отдельного узла со словами «Данные на» кроме этого нет
        expect(find.bySemanticsLabel(RegExp('Данные на')), findsOneWidget);
        handle.dispose();
      },
    );

    for (final width in [360.0, 402.0]) {
      for (final scale in [1.0, 2.0, maxIosScale]) {
        testWidgets(
          'ширина $width, масштаб $scale: текст целиком, без обрезки и разорванных слов',
          (tester) async {
            await pumpNotice(tester, width: width, textScale: scale);
            expect(tester.takeException(), isNull);
            expectNothingClipped(tester, width);
            expectParagraphFits(expectedText);
            expect(wordsThatDoNotFit(tester), isEmpty);
            expect(brokenWords(tester), isEmpty);
            // плашка растёт вместе с текстом и целиком помещается в ширину
            expect(tester.getSize(notice).width, closeTo(width, 0.5));
            final text = tester.getRect(find.text(expectedText));
            final box = tester.getRect(notice);
            expect(text.left, greaterThanOrEqualTo(box.left));
            expect(text.right, lessThanOrEqualTo(box.right + 0.5));
            expect(text.bottom, lessThanOrEqualTo(box.bottom + 0.5));
          },
        );
      }
    }

    testWidgets('на максимальном шрифте плашка выше, чем на обычном', (
      tester,
    ) async {
      await pumpNotice(tester);
      final normal = tester.getSize(notice).height;
      await pumpNotice(tester, textScale: maxIosScale);
      expect(tester.getSize(notice).height, greaterThan(normal));
    });
  });
}

bool _contains(List<int> haystack, List<int> needle) {
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var ok = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}
