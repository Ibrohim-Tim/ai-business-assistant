import 'dart:async';
import 'dart:convert';

import 'package:app/app/app.dart';
import 'package:app/core/format/money.dart';
import 'package:app/core/network/api_client.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/overview/bloc/overview_state.dart';
import 'package:app/features/overview/data/overview_api.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:app/features/overview/ui/overview_messages.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/clock_fixture.dart';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/deadlines_fixture.dart';
import '../../../support/charts_fixture.dart';
import '../../../support/capture_output.dart';
import '../../../support/overview_fixture.dart';
import '../../../support/logout_helpers.dart';

final amount = formatKopecks(150012345);
final codeScreen = find.text('Введите код активации');
final lockScreen = find.text('Приложение заблокировано');
final retry = find.text('Повторить');

/// Главный экран внутри всего приложения: роутер, `AuthCubit`, Cubit «Обзора» на маршруте `/home`.
Future<AuthCubit> pumpHome(
  WidgetTester tester,
  AuthFixture f,
  OverviewApi overview, {
  Future<void> Function()? releaseCover,
}) async {
  final auth = f.cubit();
  addTearDown(auth.close);
  await tester.pumpWidget(
    AssistantApp(
      auth: auth,
      overview: overview,
      deadlines: DeadlinesFixture().api,
      charts: ChartsFixture().api,
      clock: testClock,
      releaseCover: releaseCover ?? () async {},
    ),
  );
  await auth.start();
  await tester.pumpAndSettle();
  return auth;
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

const _toBackground = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];
const _fromBackground = [
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
];

void lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
  for (final s in states) {
    tester.binding.handleAppLifecycleStateChanged(s);
  }
}

/// Что было на экране в момент вызова «снять нативную крышку».
class CoverRelease {
  CoverRelease({
    required this.overviewVisible,
    required this.cardVisible,
    required this.lockVisible,
  });

  final bool overviewVisible;
  final bool cardVisible;
  final bool lockVisible;
}

/// Всё, что рисует «Обзор»: ни одного из этих признаков не должно остаться на экране кода или блокировки.
void expectNoOverview(String? mainText) {
  if (mainText != null) expect(find.text(mainText), findsNothing);
  expect(find.text(amount), findsNothing);
  expect(find.byKey(const Key('insight-card')), findsNothing);
  expect(find.byKey(const Key('balance-card')), findsNothing);
  expect(find.byKey(const Key('insight-skeleton')), findsNothing);
  expect(find.byKey(const Key('balance-skeleton')), findsNothing);
  expect(find.textContaining('₽'), findsNothing);
}

void main() {
  setUpAll(() => registerFallbackValue(''));

  late AuthFixture f;
  setUp(() => f = AuthFixture());

  testWidgets('/home создаёт Cubit и загружает обе секции один раз', (
    tester,
  ) async {
    final o = OverviewFixture();
    await pumpHome(tester, f, o.api);

    expect(find.text(sampleMain), findsOneWidget);
    expect(find.text(amount), findsOneWidget);
    expect(o.insightCalls, 1);
    expect(o.balanceCalls, 1);
  });

  group('приватность: данные живут только пока экран открыт', () {
    testWidgets(
      'блокировка уничтожает данные, после разблокировки загрузка заново',
      (tester) async {
        final o = OverviewFixture();
        var n = 0;
        when(o.api.dailyInsight).thenAnswer(
          (_) async =>
              card(main: n++ == 0 ? 'Первая карточка.' : 'Вторая карточка.'),
        );
        await pumpHome(tester, f, o.api);
        expect(find.text('Первая карточка.'), findsOneWidget);
        expect(find.text(amount), findsOneWidget);

        f.faceIdReturns([UnlockResult.cancelled, UnlockResult.success]);
        await background(tester, f: f, away: const Duration(minutes: 6));

        expect(lockScreen, findsOneWidget);
        expectNoOverview('Первая карточка.');

        await tester.tap(retry);
        await tester.pumpAndSettle();

        expect(find.text('Вторая карточка.'), findsOneWidget);
        expect(find.text('Первая карточка.'), findsNothing);
        expect(find.text(amount), findsOneWidget);
        verify(o.api.dailyInsight).called(2);
        verify(o.api.balance).called(2);
      },
    );

    testWidgets('данные не мелькают во время самого перехода на блокировку', (
      tester,
    ) async {
      final o = OverviewFixture();
      await pumpHome(tester, f, o.api);
      expect(find.text(amount), findsOneWidget);
      f.faceIdReturns([UnlockResult.cancelled]);

      // Возврат из фона без pumpAndSettle: смотрим на кадры во время перехода между экранами.
      final binding = tester.binding;
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        binding.handleAppLifecycleStateChanged(s);
      }
      f.now = f.now.add(const Duration(minutes: 6));
      for (final s in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        binding.handleAppLifecycleStateChanged(s);
      }
      for (final step in [
        Duration.zero,
        const Duration(milliseconds: 16),
        const Duration(milliseconds: 100),
        const Duration(milliseconds: 150),
      ]) {
        await tester.pump(step);
        expect(find.text(amount), findsNothing, reason: 'сумма в кадре $step');
        expect(
          find.text(sampleMain),
          findsNothing,
          reason: 'карточка в кадре $step',
        );
        expect(find.byKey(const Key('balance-card')), findsNothing);
        expect(find.byKey(const Key('insight-card')), findsNothing);
      }
      await tester.pumpAndSettle();
      expect(lockScreen, findsOneWidget);
    });

    testWidgets(
      'ответ, пришедший уже после блокировки, на экран не попадает и ничего не ломает',
      (tester) async {
        final o = OverviewFixture();
        final slow = Completer<InsightCard>();
        when(o.api.dailyInsight).thenAnswer((_) => slow.future);
        await pumpHome(tester, f, o.api);
        expect(find.byKey(const Key('insight-skeleton')), findsOneWidget);

        f.faceIdReturns([UnlockResult.cancelled]);
        await background(tester, f: f, away: const Duration(minutes: 6));
        expect(lockScreen, findsOneWidget);

        slow.complete(card(main: 'Запоздавшая карточка.'));
        await tester.pumpAndSettle();

        expect(lockScreen, findsOneWidget);
        expectNoOverview('Запоздавшая карточка.');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'холодный старт с токеном: пока Face ID не пройден, «Обзор» не строится и запросов данных нет',
      (tester) async {
        final o = OverviewFixture();
        final gate = Completer<UnlockResult>();
        when(() => f.biometrics.authenticate(reason: any(named: 'reason')))
            .thenAnswer((_) => gate.future);
        final auth = f.cubit();
        addTearDown(auth.close);
        await tester.pumpWidget(
          AssistantApp(
            auth: auth,
            overview: o.api,
            deadlines: DeadlinesFixture().api,
            charts: ChartsFixture().api,
            clock: testClock,
          ),
        );
        unawaited(auth.start());
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        // окно Face ID открыто и ждёт ответа
        expect(lockScreen, findsOneWidget);
        expectNoOverview(null);
        verifyNever(o.api.dailyInsight);
        verifyNever(o.api.balance);

        // отмена: блокировка остаётся, данных и запросов по-прежнему нет
        gate.complete(UnlockResult.cancelled);
        await tester.pumpAndSettle();
        expect(lockScreen, findsOneWidget);
        expectNoOverview(null);
        verifyNever(o.api.dailyInsight);
        verifyNever(o.api.balance);
        expect(auth.token, isNull, reason: 'токен без Face ID не отдаётся');

        // успех: только теперь строится «Обзор» и уходят запросы
        f.faceIdReturns([UnlockResult.success]);
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(lockScreen, findsNothing);
        expect(find.text(amount), findsOneWidget);
        expect(o.insightCalls, 1);
        expect(o.balanceCalls, 1);
      },
    );

    testWidgets('выход: экран кода, данных нет', (tester) async {
      final o = OverviewFixture();
      await pumpHome(tester, f, o.api);
      expect(find.text(amount), findsOneWidget);

      // «Выйти» на вкладке «Ещё»
      await tester.tap(find.byKey(const Key('nav-Ещё')));
      await tester.pumpAndSettle();
      await tapLogoutAndConfirm(tester, find.byKey(const Key('logout')));
      await tester.pumpAndSettle();

      expect(codeScreen, findsOneWidget);
      expectNoOverview(sampleMain);
    });
  });

  group(
    'нативная крышка снимается только после кадра с решением о блокировке',
    () {
      late List<CoverRelease> releases;

      Future<void> release() async => releases.add(
        CoverRelease(
          overviewVisible: find.text(amount).evaluate().isNotEmpty,
          cardVisible: find.text(sampleMain).evaluate().isNotEmpty,
          lockVisible: lockScreen.evaluate().isNotEmpty,
        ),
      );

      setUp(() => releases = []);

      Future<void> pump(WidgetTester tester, OverviewFixture o) async {
        await pumpHome(tester, f, o.api, releaseCover: release);
        expect(find.text(amount), findsOneWidget);
      }

      testWidgets(
        'больше 5 минут: к вызову на экране блокировка, данных «Обзора» нет',
        (tester) async {
          await pump(tester, OverviewFixture());
          f.faceIdReturns([UnlockResult.cancelled]);

          lifecycle(tester, _toBackground);
          f.now = f.now.add(const Duration(minutes: 5, seconds: 15));
          lifecycle(tester, _fromBackground);
          expect(
            releases,
            isEmpty,
            reason: 'до первого кадра крышку снимать нельзя',
          );

          await tester.pumpAndSettle();

          expect(releases, hasLength(1));
          expect(releases.single.lockVisible, isTrue);
          expect(releases.single.overviewVisible, isFalse);
          expect(releases.single.cardVisible, isFalse);
        },
      );

      testWidgets(
        'меньше 5 минут: крышка снимается, данные на месте, блокировки нет',
        (tester) async {
          await pump(tester, OverviewFixture());

          lifecycle(tester, _toBackground);
          f.now = f.now.add(const Duration(minutes: 1));
          lifecycle(tester, _fromBackground);
          expect(releases, isEmpty);

          await tester.pumpAndSettle();

          expect(releases, hasLength(1));
          expect(releases.single.lockVisible, isFalse);
          expect(releases.single.overviewVisible, isTrue);
          expect(releases.single.cardVisible, isTrue);
        },
      );

      testWidgets('снова неактивно до конца кадров: крышка остаётся', (
        tester,
      ) async {
        await pump(tester, OverviewFixture());

        lifecycle(tester, _toBackground);
        lifecycle(tester, _fromBackground);
        lifecycle(tester, [AppLifecycleState.inactive]);
        await tester.pumpAndSettle();

        expect(releases, isEmpty);

        lifecycle(tester, [AppLifecycleState.resumed]);
        await tester.pumpAndSettle();
        expect(releases, hasLength(1));
      });
    },
  );

  group('401 через настоящий ApiClient', () {
    testWidgets(
      'сессия сброшена, экран кода с пояснением, «Обзор» ничего не рисует',
      (tester) async {
        var resets = 0;
        late final AuthCubit auth;
        final client = ApiClient(
          baseUrl: Uri.parse('http://127.0.0.1:8080'),
          httpClient: MockClient(
            (_) async => http.Response('{"error":"unauthorized"}', 401),
          ),
          readToken: () => auth.token,
          onUnauthorized: () {
            resets++;
            auth.sessionExpired();
          },
        );
        auth = f.cubit();
        addTearDown(auth.close);
        await tester.pumpWidget(
          AssistantApp(
            auth: auth,
            overview: OverviewApi(client),
            deadlines: DeadlinesFixture().api,
            charts: ChartsFixture().api,
            clock: testClock,
          ),
        );
        await auth.start();
        await tester.pumpAndSettle();

        expect(codeScreen, findsOneWidget);
        expect(
          find.text('Сессия закончилась, введите новый код'),
          findsOneWidget,
        );
        expectNoOverview(null);
        expect(find.text('Главное сегодня'), findsNothing);
        expect(find.text('Остаток денег'), findsNothing);
        expect(retry, findsNothing);
        expect(resets, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('журнал и экран', () {
    testWidgets(
      'тексты ответов сервера и токен не попадают ни в print, ни на экран',
      (tester) async {
        const secret = 'SERVER-TEXT-aa11';
        final bodies = <String, http.Response>{
          'a': http.Response('{"error":"$secret"}', 500),
          'b': http.Response('$secret TOKEN-VALUE-5d2e8c1f', 200),
          'c': http.Response('{"error":"$secret"}', 429),
        };
        // Что должно появиться на экране для каждого ответа: оба запроса получают один и тот же ответ.
        final expected = <String, Map<SectionFailure, int>>{
          'a': {SectionFailure.server: 2},
          'b': {SectionFailure.badResponse: 2},
          'c': {SectionFailure.rateLimited: 1, SectionFailure.server: 1},
        };
        for (final entry in bodies.entries) {
          final output = await captureOutput(() async {
            late final AuthCubit auth;
            final client = ApiClient(
              baseUrl: Uri.parse('http://127.0.0.1:8080'),
              httpClient: MockClient((_) async => entry.value),
              readToken: () => auth.token,
              onUnauthorized: () {},
            );
            auth = AuthFixture().cubit();
            addTearDown(auth.close);
            await tester.pumpWidget(
              AssistantApp(
                auth: auth,
                overview: OverviewApi(client),
                deadlines: DeadlinesFixture().api,
                charts: ChartsFixture().api,
                clock: testClock,
              ),
            );
            await auth.start();
            await tester.pumpAndSettle();
          });
          expect(output, isEmpty, reason: 'в вывод попало: $output');
          expect(find.textContaining(secret), findsNothing);
          // Положительный контроль: «Обзор» действительно отрисован и показал свою ошибку, а не пустой экран.
          expect(find.text(insightTitle), findsOneWidget, reason: entry.key);
          for (final failure in expected[entry.key]!.entries) {
            expect(
              find.text(failureText(failure.key)),
              findsNWidgets(failure.value),
              reason: '${entry.key}: ${failure.key.name}',
            );
          }
          await tester.pumpWidget(const SizedBox());
        }
      },
    );

    testWidgets('успешный ответ тоже ничего не печатает', (tester) async {
      final output = await captureOutput(() async {
        late final AuthCubit auth;
        final client = ApiClient(
          baseUrl: Uri.parse('http://127.0.0.1:8080'),
          httpClient: MockClient((request) async {
            final body = request.url.path.endsWith('balance')
                ? {
                    'as_of': '2026-09-29',
                    'balance_kopecks': 150012345,
                    'change_30d_kopecks': null,
                    'history': <Object>[],
                  }
                : {
                    'status': 'all_clear',
                    'variant': 'calm',
                    'rule': '',
                    'tone': '',
                    'main': sampleMain,
                    'source': 'template',
                    'notes': <String>[],
                    'others': <String>[],
                    'as_of': '2026-09-29',
                  };
            return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
          }),
          readToken: () => auth.token,
          onUnauthorized: () {},
        );
        auth = AuthFixture().cubit();
        addTearDown(auth.close);
        await tester.pumpWidget(
          AssistantApp(
            auth: auth,
            overview: OverviewApi(client),
            deadlines: DeadlinesFixture().api,
            charts: ChartsFixture().api,
            clock: testClock,
          ),
        );
        await auth.start();
        await tester.pumpAndSettle();
      });
      expect(output, isEmpty);
      expect(find.text(sampleMain), findsOneWidget);
      expect(find.text(amount), findsOneWidget);
    });
  });
}
