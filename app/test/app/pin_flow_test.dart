import 'package:app/core/format/money.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/auth/ui/intro/intro_layer.dart';
import 'package:flutter/material.dart' show AppLifecycleState, Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/intro_harness.dart';
import '../support/pin_ui.dart';
import '../support/roboto.dart';

// Первый вход целиком (этап 8Б): код активации → создание кода → повтор → предложение Face ID → полное приветствие «Добро
// пожаловать» → то же схлопывание, что и после разблокировки. Короткого приветствия поверх «Обзора» нет. Блюр (заставка) на каждом
// экране: на экранах своего кода его нет. Имена и коды выдуманные.

final String _amount = formatKopecks(150012345);
const String _name = 'Алексей';
const String _activationCode = 'ABCD-EFGH-JKLM';

Future<IntroApp> _pump(
  WidgetTester tester, {
  bool biometrics = false,
  AuthFixture? fixture,
}) async {
  final f = fixture ?? AuthFixture(stored: null, withPin: false);
  when(() => f.biometrics.canUseFaceId()).thenAnswer((_) async => biometrics);
  when(
    () => f.api.activate(
      code: any(named: 'code'),
      deviceLabel: any(named: 'deviceLabel'),
    ),
  ).thenAnswer(
    (_) async => ActivatedSession(
      token: newToken,
      clientId: 'client-1',
      expiresAt: DateTime.utc(2027),
      firstName: _name,
    ),
  );
  return pumpIntroApp(tester, fixture: f);
}

Future<void> _toCreate(WidgetTester tester, IntroApp app) async {
  await app.cubit.start();
  await until(tester, find.text('Введите код активации'), maxMs: 4000);
  expect(
    await app.cubit.activate(code: _activationCode, deviceLabel: 'x'),
    ActivationOutcome.success,
  );
  await until(tester, find.text('Придумайте код'));
  await ms(tester, 400);
}

Future<void> _createAndConfirm(WidgetTester tester) async {
  await tapPin(tester, testPin);
  await until(tester, find.text('Повторите код'));
  await ms(tester, 400);
  await tapPin(tester, testPin);
}

void main() {
  setUpAll(() async {
    await loadRoboto();
    registerFallbackValue('');
  });

  group('первый вход: экраны по порядку', () {
    testWidgets(
      'код → создание (простой, несовпадение) → повтор → Face ID → «Обзор», блюр по экранам',
      (tester) async {
        final app = await _pump(tester, biometrics: true);
        await _toCreate(tester, app);
        expect(app.published, [
          true,
          false,
        ], reason: 'код активации: нужен; экран своего кода: нет');

        await tapPin(tester, '12345');
        await ms(tester, 16);
        expect(find.text('Слишком простой код'), findsOneWidget);

        await tapPin(tester, testPin);
        await until(tester, find.text('Повторите код'));
        await ms(tester, 400);
        await tapPin(tester, otherPin);
        await until(tester, find.text('Коды не совпали'));
        await ms(tester, 400);
        expect(find.text('Придумайте код'), findsOneWidget);

        await _createAndConfirm(tester);
        await until(tester, find.text('Включить Face ID?'));
        await ms(tester, 400);
        expect(
          introLayer,
          findsNothing,
          reason: 'слой приветствия только после шага Face ID',
        );
        expect(app.published, [true, false]);

        await tester.tap(find.text('Не сейчас'));
        await until(tester, find.text(_amount), maxMs: 4000);
        expect(app.f.pins.faceId, isFalse);
        expect(app.f.pins.record, isNotNull);
        expect(app.published, [
          true,
          false,
          true,
        ], reason: 'данные «Обзора» открылись: заставка нужна');
      },
    );

    testWidgets(
      'без биометрии шаг Face ID пропущен: после повтора кода сразу «Обзор»',
      (tester) async {
        final app = await _pump(tester);
        await _toCreate(tester, app);
        await _createAndConfirm(tester);
        await until(tester, find.text(_amount), maxMs: 4000);
        expect(find.text('Включить Face ID?'), findsNothing);
      },
    );

    testWidgets('«Включить Face ID» включает флаг', (tester) async {
      final app = await _pump(tester, biometrics: true);
      await _toCreate(tester, app);
      await _createAndConfirm(tester);
      await until(tester, find.text('Включить Face ID?'));
      await ms(tester, 400);
      await tester.tap(find.text('Включить Face ID'));
      await until(tester, find.text(_amount), maxMs: 4000);
      expect(app.f.pins.faceId, isTrue);
    });
  });

  group('первое приветствие и схлопывание', () {
    testWidgets(
      '«Добро пожаловать,» и имя, то же схлопывание; слой закрывает «Обзор» без заставки до расцвета',
      (tester) async {
        enableIntroMotion();
        final app = await _pump(tester);
        await _toCreate(tester, app);
        await _createAndConfirm(tester);
        await until(tester, find.byKey(introWordsKey));
        final texts = tester
            .widgetList<Text>(
              find.descendant(
                of: find.byKey(introWordsKey),
                matching: find.byType(Text),
              ),
            )
            .map((t) => t.data)
            .toList();
        expect(texts, ['Добро пожаловать,', _name]);
        expect(
          find.byKey(introKeyboardKey),
          findsNothing,
          reason: 'клавиатуры у первого приветствия нет',
        );
        expect(app.published, [
          true,
          false,
        ], reason: 'слой закрывает «Обзор»: заставка не нужна');
        final layer = tester.state<IntroLayerState>(find.byType(IntroLayer));
        expect(layer.kind, IntroKind.first);
        await until(tester, find.text(_amount), maxMs: 8000);
        await untilGone(tester, introLayer);
        expect(app.published, [true, false, true]);
        expect(
          app.cubit.hasWelcome,
          isFalse,
          reason: 'приветствие показано один раз',
        );
      },
    );

    testWidgets(
      'первое приветствие держится: последняя буква кончает появляться на 1544 мс, дальше выдержка 1600 мс, всего около 3144 мс',
      (tester) async {
        enableIntroMotion();
        final app = await _pump(tester);
        await _toCreate(tester, app);
        await _createAndConfirm(tester);
        await until(tester, find.byKey(introWordsKey));
        final layer = tester.state<IntroLayerState>(find.byType(IntroLayer));
        var shown = 0;
        while (layer.stage == IntroStage.greeting && shown < 6000) {
          await ms(tester, 10);
          shown += 10;
        }
        // «Добро пожаловать,» 17 букв: 350 + 16 × 34 + 650 = 1544 мс; имя короче (550 + 6 × 40 + 650 = 1440)
        expect(shown, closeTo(1544 + 1600, 80));
        verifyNever(
          () => app.f.biometrics.authenticate(reason: any(named: 'reason')),
        );
      },
    );

    testWidgets(
      'короткого приветствия поверх «Обзора» после разблокировки нет: сам «Обзор» без накладки',
      (tester) async {
        final app = await pumpIntroApp(tester);
        await app.cubit.start();
        await until(tester, find.text(_amount), maxMs: 4000);
        expect(introLayer, findsNothing);
        expect(app.cubit.hasWelcome, isFalse);
      },
    );
  });

  // 8Г (слой 2, E5): токен отозван на сервере, первый же защищённый запрос получает 401, `ApiClient` зовёт `AuthCubit.sessionExpired`.
  // Здесь тот же вызов после настоящего первого входа (код активации → код → повтор → Face ID отклонён → приветствие → «Обзор»), когда
  // слой приветствия уже закрылся: токен, имя и код стёрты, на экране ввод кода активации с пояснением, данных «Обзора» нет.
  group('конец сессии (401) после первого входа', () {
    Future<IntroApp> firstLogin(WidgetTester tester) async {
      enableIntroMotion();
      final app = await _pump(tester, biometrics: true);
      await _toCreate(tester, app);
      await _createAndConfirm(tester);
      await until(tester, find.text('Включить Face ID?'));
      await ms(tester, 400);
      await tester.tap(find.text('Не сейчас'));
      await until(tester, find.text(_amount), maxMs: 9000);
      await untilGone(tester, introLayer);
      await ms(tester, 500);
      expect(app.cubit.state, isA<AuthAuthenticated>());
      expect(app.f.pins.record, isNotNull);
      expect(app.f.names.value, _name);
      return app;
    }

    testWidgets(
      '401 на «Обзоре» после приветствия: экран кода активации с пояснением, токен, имя и код стёрты',
      (tester) async {
        final app = await firstLogin(tester);
        clearInteractions(app.f.tokens);

        app.cubit.sessionExpired();
        await ms(tester, 50);
        await until(tester, find.text('Введите код активации'));
        await ms(tester, 1000);

        expect(
          find.text('Сессия закончилась, введите новый код'),
          findsOneWidget,
        );
        expect(find.text(_amount), findsNothing);
        expect(find.text('Главное сегодня'), findsNothing);
        expect(
          app.cubit.state,
          const AuthNeedsCode(notice: AuthNotice.sessionExpired),
        );
        expect(app.cubit.token, isNull);
        verify(() => app.f.tokens.delete()).called(1);
        expect(app.f.names.value, isNull);
        expect(app.f.pins.record, isNull);
        expect(introLayer, findsNothing);
        expect(tester.takeException(), isNull);
        // сервер токен уже отозвал сам: второго отзыва с телефона нет
        verifyNever(() => app.f.api.revokeToken(any()));
        verifyNever(() => app.f.api.logout());
      },
    );

    testWidgets(
      'после 401 новый код активации ведёт тем же путём: создание кода, а не экран блокировки старого кода',
      (tester) async {
        final app = await firstLogin(tester);
        app.cubit.sessionExpired();
        await until(tester, find.text('Введите код активации'));

        expect(
          await app.cubit.activate(code: _activationCode, deviceLabel: 'x'),
          ActivationOutcome.success,
        );
        await until(tester, find.text('Придумайте код'));
        await ms(tester, 1000);
        expect(find.text('Введите код активации'), findsNothing);
      },
    );
  });

  group('экраны входа', () {
    testWidgets(
      'токен без записи кода (закрыли посреди создания кода): сразу «Придумайте код», код активации не спрашивается',
      (tester) async {
        final f = AuthFixture(withPin: false);
        final app = await pumpIntroApp(tester, fixture: f);
        await app.cubit.start();
        await until(tester, find.text('Придумайте код'));
        expect(find.text('Введите код активации'), findsNothing);
        verifyNever(() => f.tokens.delete());
        await tapPin(tester, testPin);
        await until(tester, find.text('Повторите код'));
      },
    );

    testWidgets(
      'создание кода: возврат из фона на 30 минут блокировки не даёт',
      (tester) async {
        final app = await _pump(tester);
        await _toCreate(tester, app);
        await tapPin(tester, '48');
        for (final s in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        app.f.now = app.f.now.add(const Duration(minutes: 30));
        for (final s in [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        await ms(tester, 100);
        expect(find.text('Придумайте код'), findsOneWidget);
        expect(introLayer, findsNothing);
        expect(app.cubit.state, const AuthCreatingPin());
      },
    );
  });
}
