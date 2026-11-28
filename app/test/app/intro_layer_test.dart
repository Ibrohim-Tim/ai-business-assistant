import 'dart:async';

import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/auth/ui/intro/intro_layer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/intro_harness.dart';
import '../support/pin_ui.dart';
import '../support/roboto.dart';

// Экран разблокировки как приветствие (этап 8Б): Face ID включён и выключен, автозапрос один раз за блокировку и только при активной
// сцене, кнопка запрашивает заново, неудача поднимает клавиатуру, «слишком много попыток» прячет кнопку, нет имени. Движение выключено
// (как во всех тестах), поэтому клавиатура и приветствие стоят на месте; хореографию проверяют `intro_choreography_test.dart`.

void main() {
  setUpAll(() async {
    await loadRoboto();
    registerFallbackValue('');
  });

  Future<IntroApp> start(
    WidgetTester tester,
    AuthFixture f, {
    bool resumed = true,
  }) async {
    final app = await pumpIntroApp(tester, fixture: f, resumed: resumed);
    await app.cubit.start();
    await ms(tester, 16);
    await ms(tester, 16);
    return app;
  }

  group('Face ID выключен или недоступен: сразу приветствие и клавиатура', () {
    testWidgets(
      'нет флага: слой с приветствием и клавиатурой, Face ID не спрашивается',
      (tester) async {
        final f = AuthFixture(faceId: false);
        f.names.value = 'Ибрагим';
        final app = await start(tester, f);
        expect(introLayer, findsOneWidget);
        expect(find.byKey(introKeyboardKey), findsOneWidget);
        expect(find.text('Введите код'), findsOneWidget);
        expect(
          faceIdKey,
          findsNothing,
          reason: 'значка Face ID нет, пока он выключен',
        );
        expect(find.text('Ибрагим'), findsOneWidget);
        verifyNever(
          () => f.biometrics.authenticate(reason: any(named: 'reason')),
        );
        expect(app.cubit.state, isA<AuthLocked>());
      },
    );

    testWidgets('Face ID недоступен на телефоне: клавиатура остаётся', (
      tester,
    ) async {
      final f = AuthFixture();
      f.faceIdReturns([UnlockResult.unavailable]);
      await start(tester, f);
      expect(find.byKey(introKeyboardKey), findsOneWidget);
    });

    testWidgets('нет имени: одна строка приветствия без запятой', (
      tester,
    ) async {
      final f = AuthFixture(faceId: false);
      await start(tester, f);
      final words = find.byKey(introWordsKey);
      expect(words, findsOneWidget);
      final texts = tester
          .widgetList<Text>(
            find.descendant(of: words, matching: find.byType(Text)),
          )
          .map((t) => t.data!)
          .toList();
      expect(texts, hasLength(1));
      expect(texts.single.contains(','), isFalse);
      expect([
        'Доброе утро',
        'Добрый день',
        'Добрый вечер',
        'Доброй ночи',
      ], contains(texts.single));
    });

    testWidgets('есть имя: две строки, первая с запятой, вторая — имя', (
      tester,
    ) async {
      final f = AuthFixture(faceId: false);
      f.names.value = 'Ибрагим';
      await start(tester, f);
      final texts = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(introWordsKey),
              matching: find.byType(Text),
            ),
          )
          .map((t) => t.data!)
          .toList();
      expect(texts, hasLength(2));
      expect(texts.first.endsWith(','), isTrue);
      expect(texts.last, 'Ибрагим');
    });

    testWidgets(
      'эмблема «Ni» сверху слева: 68 pt, слева 31, сверху 109 на экране 390 × 844',
      (tester) async {
        final f = AuthFixture(faceId: false);
        await start(tester, f);
        final badge = find.byKey(introBadgeKey);
        expect(tester.getSize(badge), const Size(68, 68));
        expect(tester.getTopLeft(badge).dx, closeTo(31, 0.01));
        expect(tester.getTopLeft(badge).dy, closeTo(109, 0.01));
      },
    );
  });

  group('Face ID включён: автозапрос', () {
    testWidgets(
      'сам при появлении экрана, когда сцена активна; успех — без клавиатуры',
      (tester) async {
        final f = AuthFixture();
        final app = await start(tester, f);
        verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
            .called(1);
        expect(app.cubit.state, isA<AuthAuthenticated>());
        expect(
          introLayer,
          findsNothing,
          reason: 'без движения слой ушёл сразу',
        );
      },
    );

    testWidgets('пока идёт системное окно, клавиатуры нет, слой показан', (
      tester,
    ) async {
      final f = AuthFixture();
      final gate = Completer<UnlockResult>();
      when(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .thenAnswer((_) => gate.future);
      await start(tester, f);
      expect(introLayer, findsOneWidget);
      expect(find.byKey(introKeyboardKey), findsNothing);
      expect(find.byKey(introWordsKey), findsOneWidget);
      gate.complete(UnlockResult.cancelled);
      await ms(tester, 16);
      await ms(tester, 16);
      expect(find.byKey(introKeyboardKey), findsOneWidget);
    });

    testWidgets('сцена неактивна: запроса нет; станет активной — один запрос', (
      tester,
    ) async {
      final f = AuthFixture();
      f.faceIdReturns([UnlockResult.cancelled]);
      final app = await pumpIntroApp(tester, fixture: f, resumed: false);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await app.cubit.start();
      await ms(tester, 16);
      await ms(tester, 16);
      verifyNever(
        () => f.biometrics.authenticate(reason: any(named: 'reason')),
      );
      expect(find.byKey(introKeyboardKey), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await ms(tester, 16);
      await ms(tester, 16);
      verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .called(1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await ms(tester, 16);
      verifyNever(
        () => f.biometrics.authenticate(reason: any(named: 'reason')),
      );
    });

    testWidgets(
      'неудача: клавиатура поднимается и не запрашивает заново сама',
      (tester) async {
        final f = AuthFixture();
        f.faceIdReturns([UnlockResult.cancelled, UnlockResult.success]);
        await start(tester, f);
        expect(find.byKey(introKeyboardKey), findsOneWidget);
        expect(
          faceIdKey,
          findsOneWidget,
          reason: 'значок Face ID справа внизу',
        );
        for (var i = 0; i < 5; i++) {
          await ms(tester, 100);
        }
        verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
            .called(1);
      },
    );

    testWidgets(
      'кнопка Face ID запрашивает заново, успех открывает приложение',
      (tester) async {
        final f = AuthFixture();
        f.faceIdReturns([UnlockResult.cancelled, UnlockResult.success]);
        final app = await start(tester, f);
        await tester.tap(faceIdKey);
        await ms(tester, 16);
        await ms(tester, 16);
        expect(app.cubit.state, isA<AuthAuthenticated>());
        verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
            .called(2);
      },
    );

    testWidgets(
      '«слишком много попыток»: значок Face ID спрятан, вход по коду, после успеха кодом значок вернулся',
      (tester) async {
        final f = AuthFixture();
        f.faceIdReturns([UnlockResult.lockedOut, UnlockResult.cancelled]);
        final app = await start(tester, f);
        expect(find.byKey(introKeyboardKey), findsOneWidget);
        expect(
          faceIdKey,
          findsNothing,
          reason: 'система заблокировала биометрию',
        );
        await tapPin(tester, testPin);
        await ms(tester, 16);
        await ms(tester, 16);
        await ms(tester, 16);
        expect(app.cubit.state, isA<AuthAuthenticated>());
        // новая блокировка: Face ID снова доступен
        app.cubit.onAppPaused();
        f.now = f.now.add(const Duration(minutes: 6));
        app.cubit.onAppReturning();
        await ms(tester, 16);
        await ms(tester, 16);
        await ms(tester, 16);
        expect(faceIdKey, findsOneWidget);
      },
    );
  });

  group('ввод кода на экране приветствия', () {
    testWidgets('верный код открывает приложение', (tester) async {
      final f = AuthFixture(faceId: false);
      final app = await start(tester, f);
      await tapPin(tester, testPin);
      await ms(tester, 16);
      await ms(tester, 16);
      await ms(tester, 16);
      expect(app.cubit.state, isA<AuthAuthenticated>());
    });

    testWidgets('неверный код: «Неверный код», точки очищены', (tester) async {
      final f = AuthFixture(faceId: false);
      await start(tester, f);
      await tapPin(tester, wrongPin);
      await ms(tester, 16);
      expect(find.text('Неверный код'), findsOneWidget);
      expect(filledDots(tester), 0);
    });

    testWidgets(
      '«Забыли код?» рисуется в самом слое, «Отмена» ничего не стирает',
      (tester) async {
        final f = AuthFixture(faceId: false);
        final app = await start(tester, f);
        await tester.tap(find.text('Забыли код?'));
        await ms(tester, 16);
        expect(
          find.text(
            'Данные на этом телефоне будут стёрты, потребуется новый код активации.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Отмена'));
        await ms(tester, 16);
        expect(app.cubit.state, isA<AuthLocked>());
        expect(f.pins.record, isNotNull);
      },
    );

    testWidgets('«Стереть данные»: всё стёрто, слой ушёл, код активации', (
      tester,
    ) async {
      final f = AuthFixture(faceId: false);
      final app = await start(tester, f);
      await tester.tap(find.text('Забыли код?'));
      await ms(tester, 16);
      await tester.tap(find.text('Стереть данные'));
      await ms(tester, 16);
      await ms(tester, 16);
      await ms(tester, 16);
      expect(app.cubit.state, isA<AuthNeedsCode>());
      expect(f.pins.isEmpty, isTrue);
      expect(introLayer, findsNothing);
      expect(find.text('Введите код активации'), findsOneWidget);
    });

    testWidgets(
      'пятая ошибка: подпись «Подождите N с» с отсчётом, клавиши закрыты и приглушены',
      (tester) async {
        final f = AuthFixture(faceId: false);
        await start(tester, f);
        for (var i = 0; i < 5; i++) {
          await tapPin(tester, wrongPin);
          await ms(tester, 700);
        }
        expect(find.text('Подождите 30 с'), findsOneWidget);
        expect(find.text('Введите код'), findsNothing);
        expect(
          find.textContaining('Слишком много'),
          findsNothing,
          reason: 'плашки больше нет',
        );
        await tester.tap(digitKey('1'), warnIfMissed: false);
        await ms(tester, 16);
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
          reason: 'клавиши приглушены',
        );
      },
    );
  });

  group('«Обзор» под слоем недоступен', () {
    testWidgets(
      'пока слой виден, касания не доходят вниз, а чтение с экрана не видит нижний слой',
      (tester) async {
        final f = AuthFixture(faceId: false);
        await start(tester, f);
        final ignore = tester.widgetList<IgnorePointer>(
          find.ancestor(
            of: find.byType(Navigator),
            matching: find.byType(IgnorePointer),
          ),
        );
        expect(ignore.any((w) => w.ignoring), isTrue);
        final exclude = tester.widgetList<ExcludeSemantics>(
          find.ancestor(
            of: find.byType(Navigator),
            matching: find.byType(ExcludeSemantics),
          ),
        );
        expect(exclude.any((w) => w.excluding), isTrue);
      },
    );
  });
}
