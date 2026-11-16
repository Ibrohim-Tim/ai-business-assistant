import 'dart:async';

import 'package:app/app/money_loader.dart';
import 'package:app/app/app.dart';
import 'package:app/app/config_error_screen.dart';
import 'package:app/app/router.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/config/api_config.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/clock_fixture.dart';

import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/deadlines_fixture.dart';
import '../support/charts_fixture.dart';
import '../support/overview_fixture.dart';
import '../support/logout_helpers.dart';

Future<AuthCubit> pumpApp(
  WidgetTester tester,
  AuthFixture f, {
  bool start = true,
}) async {
  final cubit = f.cubit();
  addTearDown(cubit.close);
  await tester.pumpWidget(
    AssistantApp(
      auth: cubit,
      overview: OverviewFixture().api,
      deadlines: DeadlinesFixture().api,
      charts: ChartsFixture().api,
      clock: testClock,
    ),
  );
  if (start) {
    await cubit.start();
  }
  await tester.pumpAndSettle();
  return cubit;
}

final codeScreen = find.text('Введите код активации');
final lockScreen = find.text('Приложение заблокировано');
final retryButton = find.text('Повторить');

/// Главный экран: заголовок «Обзор» (название клиента на «Обзоре» не показывается).
final homeName = find.byKey(const Key('overview-title'));
final navMore = find.byKey(const Key('nav-Ещё'));
final logoutButton = find.byKey(const Key('logout'));

/// Открывает вкладку «Ещё», где «Выйти».
Future<void> openMore(WidgetTester tester) async {
  await tester.tap(navMore);
  await tester.pumpAndSettle();
}

Future<void> background(
  WidgetTester tester, {
  required AuthFixture f,
  required Duration away,
}) async {
  final binding = tester.binding;
  for (final s in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    binding.handleAppLifecycleStateChanged(s);
  }
  f.now = f.now.add(away);
  for (final s in [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    binding.handleAppLifecycleStateChanged(s);
  }
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => registerFallbackValue(''));

  late AuthFixture f;
  setUp(() => f = AuthFixture());

  group('маршрутизация по состоянию сессии', () {
    testWidgets('путь для каждого состояния', (tester) async {
      expect(pathFor(const AuthStarting()), '/start');
      expect(pathFor(const AuthConnecting()), '/start');
      expect(pathFor(const AuthNeedsCode()), '/code');
      expect(pathFor(const AuthLocked()), '/lock');
      expect(
        pathFor(const AuthUnavailable(UnavailableReason.network)),
        '/unavailable',
      );
      expect(pathFor(const AuthAuthenticated(testProfile)), '/home');
    });

    testWidgets('токена нет — экран кода', (tester) async {
      f = AuthFixture(stored: null);
      await pumpApp(tester, f);
      expect(codeScreen, findsOneWidget);
    });

    testWidgets('токен и Face ID — «Обзор» без названия клиента, оно в «Ещё»', (
      tester,
    ) async {
      await pumpApp(tester, f);
      expect(homeName, findsOneWidget);
      expect(find.text('ООО Ромашка'), findsNothing);
      expect(find.text('Розница'), findsNothing);
      // «Выйти» и название клиента не на «Обзоре», а на вкладке «Ещё»
      expect(logoutButton, findsNothing);
      await openMore(tester);
      expect(find.text('ООО Ромашка'), findsOneWidget);
      expect(find.text('Розница'), findsOneWidget);
      expect(logoutButton, findsOneWidget);
    });

    testWidgets('переход на /home без входа возвращает на экран кода', (
      tester,
    ) async {
      f = AuthFixture(stored: null);
      await pumpApp(tester, f);

      GoRouter.of(tester.element(codeScreen)).go('/home');
      await tester.pumpAndSettle();

      expect(codeScreen, findsOneWidget);
      expect(homeName, findsNothing);
    });

    testWidgets('переход на экран кода при входе возвращает на главный', (
      tester,
    ) async {
      await pumpApp(tester, f);

      GoRouter.of(tester.element(homeName)).go('/code');
      await tester.pumpAndSettle();

      expect(homeName, findsOneWidget);
      expect(codeScreen, findsNothing);
    });

    testWidgets('неизвестный путь заменяется допустимым', (tester) async {
      await pumpApp(tester, f);
      GoRouter.of(tester.element(homeName)).go('/reports/secret');
      await tester.pumpAndSettle();
      expect(homeName, findsOneWidget);
    });
  });

  group('блокировка', () {
    testWidgets(
      'Face ID отменён: экран блокировки, «Повторить» открывает приложение',
      (tester) async {
        f.faceIdReturns([UnlockResult.cancelled, UnlockResult.success]);
        final cubit = await pumpApp(tester, f);

        expect(lockScreen, findsOneWidget);
        expect(retryButton, findsOneWidget);
        expect(homeName, findsNothing);
        expect(cubit.token, isNull);

        await tester.tap(retryButton);
        await tester.pumpAndSettle();

        expect(homeName, findsOneWidget);
        expect(lockScreen, findsNothing);
        verify(() => f.biometrics.authenticate(reason: any(named: 'reason')))
            .called(2);
      },
    );

    testWidgets('пока идёт запрос Face ID, вместо кнопки индикатор', (
      tester,
    ) async {
      final gate = Completer<UnlockResult>();
      when(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .thenAnswer((_) => gate.future);
      final cubit = f.cubit();
      addTearDown(cubit.close);
      await tester.pumpWidget(
        AssistantApp(
          auth: cubit,
          overview: OverviewFixture().api,
          deadlines: DeadlinesFixture().api,
          charts: ChartsFixture().api,
          clock: testClock,
        ),
      );
      unawaited(cubit.start());
      await tester.pump();
      await tester.pump();

      expect(lockScreen, findsOneWidget);
      expect(retryButton, findsNothing);
      expect(find.byType(MoneyLoader), findsOneWidget);

      gate.complete(UnlockResult.cancelled);
      await tester.pumpAndSettle();
      expect(retryButton, findsOneWidget);
    });

    testWidgets('Face ID недоступен: пояснение на экране блокировки', (
      tester,
    ) async {
      f.faceIdReturns([UnlockResult.unavailable]);
      await pumpApp(tester, f);
      expect(
        find.textContaining('недоступны ни Face ID, ни код-пароль'),
        findsOneWidget,
      );
    });

    testWidgets(
      'возврат из фона дольше 5 минут: блокировка, главный экран не виден',
      (tester) async {
        final cubit = await pumpApp(tester, f);
        expect(homeName, findsOneWidget);
        f.faceIdReturns([UnlockResult.cancelled, UnlockResult.success]);

        await background(tester, f: f, away: const Duration(minutes: 6));

        expect(lockScreen, findsOneWidget);
        expect(homeName, findsNothing);
        expect(cubit.token, isNull);

        await tester.tap(retryButton);
        await tester.pumpAndSettle();
        expect(homeName, findsOneWidget);
      },
    );

    testWidgets('возврат из фона быстрее 5 минут: остаёмся в приложении', (
      tester,
    ) async {
      await pumpApp(tester, f);
      await background(tester, f: f, away: const Duration(minutes: 4));
      expect(homeName, findsOneWidget);
      expect(lockScreen, findsNothing);
    });
  });

  group('связь и сессия', () {
    testWidgets('нет связи: экран повтора, «Повторить» загружает профиль', (
      tester,
    ) async {
      var calls = 0;
      when(() => f.api.me()).thenAnswer((_) async {
        if (calls++ == 0) throw const ApiNetworkError();
        return testProfile;
      });
      await pumpApp(tester, f);

      expect(find.textContaining('Нет связи с сервером'), findsOneWidget);
      await tester.tap(retryButton);
      await tester.pumpAndSettle();

      expect(homeName, findsOneWidget);
    });

    testWidgets('сервер недоступен: свой текст', (tester) async {
      f.meThrows(const ApiServerError(503));
      await pumpApp(tester, f);
      expect(find.textContaining('Сервер временно недоступен'), findsOneWidget);
    });

    testWidgets('сервер не принял токен: экран кода с пояснением', (
      tester,
    ) async {
      f.meThrows(const ApiUnauthorized());
      await pumpApp(tester, f);

      expect(codeScreen, findsOneWidget);
      expect(
        find.text('Сессия закончилась, введите новый код'),
        findsOneWidget,
      );
    });
  });

  group('выход', () {
    testWidgets(
      '«Выйти»: сервер уведомлён, токен стёрт, экран кода без пояснения',
      (tester) async {
        await pumpApp(tester, f);

        await openMore(tester);
        await tapLogoutAndConfirm(tester, logoutButton);
        await tester.pumpAndSettle();

        expect(codeScreen, findsOneWidget);
        expect(find.textContaining('Сессия закончилась'), findsNothing);
        verify(() => f.api.logout()).called(1);
        verify(() => f.tokens.delete()).called(1);
      },
    );

    testWidgets('сервер не ответил: токен всё равно стёрт, есть пояснение', (
      tester,
    ) async {
      when(() => f.api.logout())
          .thenAnswer((_) async => throw const ApiNetworkError());
      await pumpApp(tester, f);

      await openMore(tester);
      await tapLogoutAndConfirm(tester, logoutButton);
      await tester.pumpAndSettle();

      expect(codeScreen, findsOneWidget);
      expect(find.textContaining('Сервер не ответил'), findsOneWidget);
      verify(() => f.tokens.delete()).called(1);
    });
  });

  group('ошибка настройки адреса', () {
    for (final problem in ApiConfigProblem.values) {
      testWidgets('${problem.name}: понятное сообщение без адреса', (
        tester,
      ) async {
        await tester.pumpWidget(ConfigErrorApp(problem: problem));

        expect(find.text('Приложение не настроено'), findsOneWidget);
        expect(find.text(ConfigErrorApp.message(problem)), findsOneWidget);
      });
    }

    for (final b in Brightness.values) {
      testWidgets('экран ошибки настройки следует теме системы (${b.name})', (
        tester,
      ) async {
        tester.platformDispatcher.platformBrightnessTestValue = b;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        await tester.pumpWidget(
          const ConfigErrorApp(problem: ApiConfigProblem.invalid),
        );
        final theme = Theme.of(tester.element(find.byType(Scaffold)));
        expect(theme.brightness, b);
        expect(theme.scaffoldBackgroundColor, AppPalette.of(b).background);
      });
    }

    test('у каждой проблемы своё непустое сообщение', () {
      final messages = ApiConfigProblem.values
          .map(ConfigErrorApp.message)
          .toSet();
      expect(messages, hasLength(ApiConfigProblem.values.length));
      expect(messages, everyElement(isNotEmpty));
    });
  });
}
