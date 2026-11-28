import 'dart:io';

import 'package:app/app/theme.dart';
import 'package:app/features/auth/domain/pin_attempts.dart';
import 'package:app/features/auth/ui/intro/intro_layer.dart';
import 'package:app/features/auth/ui/pin_pad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/intro_harness.dart';
import '../support/pin_ui.dart';
import '../support/roboto.dart';

// Неверный код (8К, пункт 4, вариант A): точки кораллом и дрожь, подпись «Неверный код», подсказка о попытках под точками, пауза с
// отсчётом; плашки с иконкой предупреждения больше нет. Имена и коды выдуманные.

final Color _coral = BrandColors.errorCoral;

Future<IntroApp> _show(
  WidgetTester tester, {
  Size size = const Size(402, 874),
  bool motion = false,
  bool reduced = false,
}) async {
  if (motion || reduced) enableIntroMotion();
  if (reduced) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
  }
  final f = AuthFixture(faceId: false);
  final app = await pumpIntroApp(tester, fixture: f);
  tester.view.physicalSize = size;
  await app.cubit.start();
  await until(tester, find.byKey(introKeyboardKey), maxMs: 6000);
  await tester.pump(const Duration(milliseconds: 2200));
  return app;
}

Finder _dot(String kind, int i) => find.byKey(ValueKey('pin-dot-$kind-$i'));

Color _dotFill(WidgetTester tester, Finder f) =>
    ((tester.widget<Container>(f).decoration! as BoxDecoration).color)!;

Color _dotBorder(WidgetTester tester, Finder f) =>
    ((tester.widget<Container>(f).decoration! as BoxDecoration).border!
            as Border)
        .top
        .color;

Future<void> _wrong(WidgetTester tester) async {
  await tapPin(tester, wrongPin);
  await tester.pump();
}

Color? _titleColor(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('pin-title'))).style?.color;

String _titleText(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('pin-title'))).data!;

Offset _shakeOffset(WidgetTester tester) {
  final t = tester.widget<Transform>(
    find.byKey(const ValueKey('pin-dots-shake')),
  );
  final m = t.transform.storage;
  return Offset(m[12], m[13]);
}

void main() {
  setUpAll(() async {
    await loadRoboto();
    registerFallbackValue('');
  });

  group('склонение и подсказка (чистые функции)', () {
    test('попытка / попытки / попыток', () {
      const expected = {
        0: 'попыток',
        1: 'попытка',
        2: 'попытки',
        3: 'попытки',
        4: 'попытки',
        5: 'попыток',
        9: 'попыток',
        10: 'попыток',
        11: 'попыток',
        12: 'попыток',
        13: 'попыток',
        14: 'попыток',
        15: 'попыток',
        20: 'попыток',
        21: 'попытка',
        22: 'попытки',
        24: 'попытки',
        25: 'попыток',
        31: 'попытка',
        101: 'попытка',
        111: 'попыток',
        112: 'попыток',
        121: 'попытка',
      };
      expected.forEach(
        (n, word) => expect(pinAttemptsWord(n), word, reason: '$n'),
      );
    });

    test('секунду / секунды / секунд', () {
      expect(pinSecondsWord(1), 'секунду');
      expect(pinSecondsWord(2), 'секунды');
      expect(pinSecondsWord(5), 'секунд');
      expect(pinSecondsWord(11), 'секунд');
      expect(pinSecondsWord(21), 'секунду');
      expect(pinSecondsWord(30), 'секунд');
    });

    test(
      'подсказка по счётчику неверных 0…10: до паузы, пауза, до сброса, сброс',
      () {
        expect(pinAttemptsHint(0, paused: false), isNull);
        expect(pinAttemptsHint(1, paused: false), 'Осталось 4 попытки');
        expect(pinAttemptsHint(2, paused: false), 'Осталось 3 попытки');
        expect(pinAttemptsHint(3, paused: false), 'Осталось 2 попытки');
        expect(pinAttemptsHint(4, paused: false), 'Осталось 1 попытка');
        expect(
          pinAttemptsHint(5, paused: true),
          isNull,
          reason: 'пауза: вместо подсказки подпись «Подождите N с»',
        );
        expect(pinAttemptsHint(5, paused: false), isNull);
        expect(
          pinAttemptsHint(6, paused: false),
          'Осталось 4 попытки до сброса входа',
        );
        expect(
          pinAttemptsHint(7, paused: false),
          'Осталось 3 попытки до сброса входа',
        );
        expect(
          pinAttemptsHint(8, paused: false),
          'Осталось 2 попытки до сброса входа',
        );
        expect(
          pinAttemptsHint(9, paused: false),
          'Осталось 1 попытка до сброса входа',
        );
        expect(
          pinAttemptsHint(10, paused: false),
          isNull,
          reason: 'сброс: прежнее поведение',
        );
        expect(pinAttemptsHint(11, paused: false), isNull);
      },
    );

    test('подпись паузы и текст для чтения с экрана', () {
      expect(pinPauseWaitText(30), 'Подождите 30 с');
      expect(
        pinWrongAnnouncement(2, paused: false, pauseSeconds: 0),
        'Неверный код. Осталось 3 попытки',
      );
      expect(
        pinWrongAnnouncement(5, paused: true, pauseSeconds: 30),
        'Неверный код. Подождите 30 секунд',
      );
      for (final (n, word) in [
        (1, 'секунду'),
        (2, 'секунды'),
        (5, 'секунд'),
        (11, 'секунд'),
        (21, 'секунду'),
      ]) {
        expect(
          pinWrongAnnouncement(5, paused: true, pauseSeconds: n),
          'Неверный код. Подождите $n $word',
        );
      }
      expect(
        pinWrongAnnouncement(7, paused: false, pauseSeconds: 0),
        'Неверный код. Осталось 3 попытки до сброса входа',
      );
    });

    test('дрожь: -12, 10, -8, 5, 0 за 420 мс, ease-out, начинается и кончается нулём', () {
      expect(pinShakeOffsets, [-12, 10, -8, 5, 0]);
      expect(pinShakeDuration.inMilliseconds, 420);
      expect(pinShakeOffsetAt(0), 0);
      expect(pinShakeOffsetAt(1), closeTo(0, 1e-9));
      // экстремумы по порядку: −12, 10, −8, 5
      final extrema = <double>[];
      var prev = 0.0;
      var prevDir = 0;
      for (var i = 1; i <= 4000; i++) {
        final v = pinShakeOffsetAt(i / 4000);
        final dir = (v - prev).sign.toInt();
        if (prevDir != 0 && dir != 0 && dir != prevDir) extrema.add(prev);
        if (dir != 0) prevDir = dir;
        prev = v;
      }
      expect(extrema.length, greaterThanOrEqualTo(3));
      expect(extrema[0], closeTo(-12, 0.1));
      expect(extrema[1], closeTo(10, 0.1));
      expect(extrema[2], closeTo(-8, 0.1));
      // ease-out: первый размах (−12) завершается раньше пятой доли времени
      var tFirst = 0.0;
      for (var i = 1; i <= 1000; i++) {
        if (pinShakeOffsetAt(i / 1000) <= -11.99) {
          tFirst = i / 1000;
          break;
        }
      }
      expect(tFirst, lessThan(0.2), reason: 'ease-out ускоряет начало');
    });

    test('сроки: очистка 550 мс (без движения 300), подпись 2000, подсказка 3300, появление 250, уход 300, сдвиг 4', () {
      expect(pinErrorClear.inMilliseconds, 550);
      expect(pinErrorClearStill.inMilliseconds, 300);
      expect(pinErrorTitleDuration.inMilliseconds, 2000);
      expect(pinHintDuration.inMilliseconds, 3300);
      expect(pinHintIn.inMilliseconds, 250);
      expect(pinHintOut.inMilliseconds, 300);
      expect(pinHintRise, 4);
      expect(_coral, const Color(0xFFFF9C8F));
    });
  });

  group('точки и подпись', () {
    testWidgets(
      'неверный код: точки кораллом (заливка и рамка), через 550 мс очищаются',
      (tester) async {
        await _show(tester, motion: true);
        await _wrong(tester);
        for (var i = 0; i < 5; i++) {
          expect(_dot('error', i), findsOneWidget, reason: 'точка $i');
          expect(_dotFill(tester, _dot('error', i)), _coral);
          expect(_dotBorder(tester, _dot('error', i)), _coral);
        }
        await tester.pump(const Duration(milliseconds: 530));
        expect(
          _dot('error', 0),
          findsOneWidget,
          reason: 'до 550 мс всё ещё кораллом',
        );
        await tester.pump(const Duration(milliseconds: 40));
        expect(_dot('error', 0), findsNothing);
        for (var i = 0; i < 5; i++) {
          expect(_dot('empty', i), findsOneWidget, reason: 'очищены, точка $i');
        }
      },
    );

    testWidgets(
      'подпись «Неверный код» кораллом, через 2000 мс снова «Введите код»',
      (tester) async {
        await _show(tester, motion: true);
        expect(_titleText(tester), 'Введите код');
        expect(_titleColor(tester), isNot(_coral));
        await _wrong(tester);
        expect(_titleText(tester), 'Неверный код');
        expect(_titleColor(tester), _coral);
        await tester.pump(const Duration(milliseconds: 1950));
        expect(_titleText(tester), 'Неверный код');
        await tester.pump(const Duration(milliseconds: 100));
        expect(_titleText(tester), 'Введите код');
        expect(_titleColor(tester), isNot(_coral));
      },
    );

    testWidgets('дрожь: смещения по формуле за 420 мс, потом ровно 0', (
      tester,
    ) async {
      await _show(tester, motion: true);
      await _wrong(tester);
      var seenNegative = false;
      var seenPositive = false;
      var elapsed = 0;
      while (elapsed < 400) {
        await tester.pump(const Duration(milliseconds: 20));
        elapsed += 20;
        final dx = _shakeOffset(tester).dx;
        expect(
          dx,
          closeTo(pinShakeOffsetAt(elapsed / 420), 1.5),
          reason: '$elapsed мс',
        );
        if (dx < -4) seenNegative = true;
        if (dx > 4) seenPositive = true;
      }
      expect(seenNegative && seenPositive, isTrue);
      await tester.pump(const Duration(milliseconds: 60));
      expect(_shakeOffset(tester).dx, closeTo(0, 1e-9));
    });

    testWidgets(
      '«Уменьшить движение»: без дрожи, точки на 300 мс кораллом и очищаются',
      (tester) async {
        await _show(tester, reduced: true);
        await _wrong(tester);
        for (var i = 0; i < 15; i++) {
          expect(_shakeOffset(tester).dx, 0, reason: 'нет дрожи, кадр $i');
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(_dot('error', 0), findsOneWidget);
        expect(_dotFill(tester, _dot('error', 0)), _coral);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        expect(_dot('error', 0), findsNothing, reason: 'после 300 мс очищены');
        expect(
          _titleText(tester),
          'Неверный код',
          reason: 'подпись и подсказка как обычно',
        );
        await tester.pump(const Duration(milliseconds: 1800));
        expect(_titleText(tester), 'Введите код');
      },
    );

    testWidgets('ввод закрыт, пока точки кораллом: цифры не принимаются', (
      tester,
    ) async {
      await _show(tester, motion: true);
      await _wrong(tester);
      await tester.tap(digitKey('1'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(filledDots(tester), 0);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(digitKey('1'));
      await tester.pump();
      expect(filledDots(tester), 1, reason: 'после очистки ввод открыт');
    });
  });

  group('подсказка под точками', () {
    testWidgets(
      '«Осталось 4 попытки»: появляется за 250 мс со сдвигом 4 pt, коралловая, 14 pt, на месте 360 / 844',
      (tester) async {
        await _show(tester, motion: true);
        expect(find.byKey(const ValueKey('pin-hint')), findsNothing);
        await _wrong(tester);
        final hint = find.byKey(const ValueKey('pin-hint'));
        expect(hint, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 125));
        final op = tester
            .widget<Opacity>(
              find.ancestor(of: hint, matching: find.byType(Opacity)).first,
            )
            .opacity;
        expect(op, closeTo(0.5, 0.1));
        await tester.pump(const Duration(milliseconds: 150));
        final text = tester.widget<Text>(hint);
        expect(text.data, 'Осталось 4 попытки');
        expect(text.style!.color, _coral);
        final k = 402 / 390;
        expect(text.style!.fontSize, closeTo(14 * k, 0.01));
        expect(
          tester.getTopLeft(hint).dy,
          closeTo(302 / 844 * 874 + 58 * k, 1.5),
        );
        expect(
          tester
              .widget<Opacity>(
                find.ancestor(of: hint, matching: find.byType(Opacity)).first,
              )
              .opacity,
          1,
        );
      },
    );

    testWidgets(
      'сдвиг появления: подсказка стартует на 4 pt ниже и встаёт на место',
      (tester) async {
        await _show(tester, motion: true);
        await _wrong(tester);
        final hint = find.byKey(const ValueKey('pin-hint'));
        final start = tester.getTopLeft(hint).dy;
        await tester.pump(const Duration(milliseconds: 125));
        final middle = tester.getTopLeft(hint).dy;
        await tester.pump(const Duration(milliseconds: 200));
        final end = tester.getTopLeft(hint).dy;
        expect(start - end, closeTo(4, 0.1), reason: 'сдвиг 4 pt вниз → 0');
        expect(
          middle - end,
          closeTo(2, 0.8),
          reason: 'на середине появления примерно половина',
        );
      },
    );

    testWidgets('исчезает за 300 мс при первой же следующей цифре', (
      tester,
    ) async {
      await _show(tester, motion: true);
      await _wrong(tester);
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byKey(const ValueKey('pin-hint')), findsOneWidget);
      await tester.tap(digitKey('1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        find.byKey(const ValueKey('pin-hint')),
        findsOneWidget,
        reason: 'уходит плавно',
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('pin-hint')), findsNothing);
    });

    testWidgets('сама исчезает через ≈ 3300 мс от ошибки (уход 300 мс)', (
      tester,
    ) async {
      await _show(tester, motion: true);
      await _wrong(tester);
      await tester.pump(const Duration(milliseconds: 3250));
      expect(find.byKey(const ValueKey('pin-hint')), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 320));
      expect(find.byKey(const ValueKey('pin-hint')), findsNothing);
    });

    testWidgets(
      'счётчик: 1…4 неверных до паузы, на пятой пауза «Подождите 30 с» с отсчётом и закрытыми клавишами, после паузы «до сброса входа»',
      (tester) async {
        final app = await _show(tester, motion: true);
        const expected = [
          'Осталось 4 попытки',
          'Осталось 3 попытки',
          'Осталось 2 попытки',
          'Осталось 1 попытка',
        ];
        for (var i = 0; i < 4; i++) {
          await _wrong(tester);
          expect(
            find.text(expected[i]),
            findsOneWidget,
            reason: '${i + 1}-я ошибка',
          );
          await tester.pump(const Duration(milliseconds: 700));
        }
        await _wrong(tester);
        await tester.pump(const Duration(milliseconds: 700));
        expect(find.text('Подождите 30 с'), findsOneWidget);
        expect(
          find.textContaining('Осталось'),
          findsNothing,
          reason: 'на пятой подсказки нет',
        );
        expect(_titleColor(tester), _coral);
        // клавиши приглушены и не нажимаются
        await tester.tap(digitKey('1'), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 50));
        expect(filledDots(tester), 0);
        expect(
          tester
              .widget<Opacity>(
                find
                    .ancestor(of: digitKey('1'), matching: find.byType(Opacity))
                    .first,
              )
              .opacity,
          lessThan(1),
        );
        // отсчёт каждую секунду
        app.f.now = app.f.now.add(const Duration(seconds: 3));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Подождите 27 с'), findsOneWidget);
        app.f.now = app.f.now.add(const Duration(seconds: 2));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Подождите 25 с'), findsOneWidget);
        // после паузы подпись возвращается, клавиши открыты, шестая ошибка: «Осталось 4 попытки до сброса входа»
        app.f.now = app.f.now.add(const Duration(seconds: 40));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('Введите код'), findsOneWidget);
        await _wrong(tester);
        expect(find.text('Осталось 4 попытки до сброса входа'), findsOneWidget);
      },
    );
  });

  group('отдача и чтение с экрана', () {
    testWidgets(
      'тактильная отдача heavyImpact при ошибке, объявление «Неверный код. Осталось N попыток»',
      (tester) async {
        final haptics = <String>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              haptics.add(call.arguments as String);
            }
            return null;
          },
        );
        final announced = <String>[];
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              (message) async {
                if (message is Map && message['type'] == 'announce') {
                  announced.add((message['data'] as Map)['message'] as String);
                }
                return null;
              },
            );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
          tester.binding.defaultBinaryMessenger
              .setMockDecodedMessageHandler<dynamic>(
                SystemChannels.accessibility,
                null,
              );
        });
        await _show(tester, motion: true);
        haptics.clear();
        await _wrong(tester);
        expect(haptics, contains('HapticFeedbackType.heavyImpact'));
        expect(haptics, isNot(contains('HapticFeedbackType.lightImpact')));
        await tester.pump(const Duration(milliseconds: 100));
        expect(announced, contains('Неверный код. Осталось 4 попытки'));
      },
    );
  });

  // 8Д (слой 5): подпись паузы «Подождите N с» читается как обычный текст (узел с текущим значением), но НЕ live-region: отсчёт каждую
  // секунду VoiceOver объявлял бы заново (спам). Объявление одно, при начале паузы («Неверный код. Подождите 30 секунд»).
  group('пауза и чтение с экрана (8Д)', () {
    testWidgets(
      'подпись паузы: узел с текущим значением без live-region, объявление один раз за паузу, а не на каждый тик',
      (tester) async {
        final handle = tester.ensureSemantics();
        final announced = <String>[];
        tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<dynamic>(
              SystemChannels.accessibility,
              (message) async {
                if (message is Map && message['type'] == 'announce') {
                  announced.add((message['data'] as Map)['message'] as String);
                }
                return null;
              },
            );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger
              .setMockDecodedMessageHandler<dynamic>(
                SystemChannels.accessibility,
                null,
              );
        });
        final app = await _show(tester, motion: true);
        for (var i = 0; i < 5; i++) {
          await _wrong(tester);
          await tester.pump(const Duration(milliseconds: 700));
        }
        bool live(String label) => tester
            .getSemantics(find.bySemanticsLabel(label))
            .getSemanticsData()
            .flagsCollection
            .isLiveRegion;
        expect(find.bySemanticsLabel('Подождите 30 с'), findsOneWidget);
        expect(live('Подождите 30 с'), isFalse);
        final atStart = announced
            .where((m) => m.contains('Подождите'))
            .toList();
        expect(atStart, ['Неверный код. Подождите 30 секунд']);
        // отсчёт идёт, подпись обновляется (читаема), новых объявлений нет
        for (final left in [27, 25, 20, 10]) {
          app.f.now = app.f.now.add(Duration(seconds: left == 27 ? 3 : 2));
          await tester.pump(const Duration(seconds: 1));
          await tester.pump(const Duration(milliseconds: 100));
          final shown = find.byKey(const ValueKey('pin-title'));
          final text = tester.widget<Text>(shown).data!;
          expect(text, startsWith('Подождите '));
          expect(find.bySemanticsLabel(text), findsOneWidget);
          expect(live(text), isFalse, reason: 'отсчёт не live-region');
        }
        expect(
          announced.where((m) => m.contains('Подождите')).length,
          1,
          reason: 'объявление паузы одно за паузу, не на каждый тик',
        );
        expect(
          announced.length,
          5,
          reason: 'по одному объявлению на каждый неверный код',
        );
        handle.dispose();
      },
    );
  });

  group('раскладка не двигается и плашки нет', () {
    testWidgets(
      'места подписи, точек и клавиш те же до ошибки, во время неё и после',
      (tester) async {
        await _show(tester, motion: true);
        Rect title() => tester.getRect(find.byKey(const ValueKey('pin-title')));
        Offset firstKey() =>
            tester.getTopLeft(find.byKey(const ValueKey('pin-dot-empty-0')));
        final before = (
          title().topLeft,
          firstKey(),
          tester.getRect(find.byKey(introKeyboardKey)).top,
        );
        await _wrong(tester);
        await tester.pump(const Duration(milliseconds: 200));
        expect(title().topLeft, before.$1);
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('pin-dot-error-0'))).dy,
          closeTo(before.$2.dy, 0.01),
        );
        expect(tester.getRect(find.byKey(introKeyboardKey)).top, before.$3);
        await tester.pump(const Duration(milliseconds: 4000));
        expect(title().topLeft, before.$1);
        expect(firstKey(), before.$2);
        expect(tester.getRect(find.byKey(introKeyboardKey)).top, before.$3);
      },
    );

    test('в исходниках слоя нет плашки, иконки предупреждения и прежних текстов плашек', () {
      final code = File('lib/features/auth/ui/intro/intro_layer.dart')
          .readAsLinesSync()
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      for (final banned in [
        'warning_amber',
        'Icons.warning',
        'Icons.error',
        'Icons.report',
        '⚠',
        '_message(',
        'pinWipeWarningText',
        'pinPauseText',
        'loginCard.withValues',
      ]) {
        expect(code.contains(banned), isFalse, reason: banned);
      }
    });
  });
}
