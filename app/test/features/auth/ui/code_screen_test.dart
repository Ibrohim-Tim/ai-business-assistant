import 'dart:async';

import 'package:app/app/money_loader.dart';
import 'package:app/app/app.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/core/storage/token_store.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/auth/ui/code_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/clock_fixture.dart';

import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/deadlines_fixture.dart';
import '../../../support/charts_fixture.dart';
import '../../../support/overview_fixture.dart';
import '../../../support/capture_output.dart';

const validInput = 'abcd efgh jklm';
const shown = 'ABCD-EFGH-JKLM';
const normalized = 'ABCDEFGHJKLM';
const deviceLabel = 'iOS · Test';

final field = find.byType(TextField);
final submit = find.byType(FilledButton);

String fieldText(WidgetTester tester) =>
    tester.widget<TextField>(field).controller!.text;

bool submitEnabled(WidgetTester tester) =>
    tester.widget<FilledButton>(submit).onPressed != null;

Future<AuthCubit> pumpScreen(
  WidgetTester tester,
  AuthFixture f, {
  Future<String> Function()? readLabel,
}) async {
  final cubit = f.cubit();
  addTearDown(cubit.close);
  await cubit.startUnlocked();
  await tester.pumpWidget(
    BlocProvider<AuthCubit>.value(
      value: cubit,
      child: MaterialApp(
        theme: buildAppTheme(),
        home: CodeScreen(readLabel: readLabel ?? () async => deviceLabel),
      ),
    ),
  );
  await tester.pump();
  return cubit;
}

Future<void> enter(WidgetTester tester, String text) async {
  await tester.enterText(field, text);
  await tester.pump();
}

Future<void> submitValidCode(WidgetTester tester) async {
  await enter(tester, validInput);
  await tester.tap(submit);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => registerFallbackValue(''));

  late AuthFixture f;
  setUp(() => f = AuthFixture(stored: null));

  void activateThrows(ApiException error) {
    when(
      () => f.api.activate(
        code: any(named: 'code'),
        deviceLabel: any(named: 'deviceLabel'),
      ),
    ).thenAnswer((_) async => throw error);
  }

  group('поле', () {
    testWidgets('без автоподстановок, подсказок и сохранения', (tester) async {
      await pumpScreen(tester, f);
      final textField = tester.widget<TextField>(field);

      expect(textField.autocorrect, isFalse);
      expect(textField.enableSuggestions, isFalse);
      expect(textField.enableIMEPersonalizedLearning, isFalse);
      expect(textField.autofillHints, isEmpty);
      expect(textField.restorationId, isNull);
    });

    testWidgets(
      'ввод и вставка расставляют дефисы и переводят в верхний регистр',
      (tester) async {
        await pumpScreen(tester, f);

        await enter(tester, validInput);
        expect(fieldText(tester), shown);

        await enter(tester, '');
        await enter(tester, 'abcd-efgh-jklm');
        expect(fieldText(tester), shown);

        await enter(tester, '');
        await enter(tester, ' abcd\nefgh\r\njklm extra');
        expect(fieldText(tester), shown);
      },
    );

    testWidgets('«ſ» остаётся в поле и кнопку не включает', (tester) async {
      await pumpScreen(tester, f);
      await enter(tester, 'abcdefghjklſ');
      expect(fieldText(tester), 'ABCD-EFGH-JKLſ');
      expect(submitEnabled(tester), isFalse);
    });
  });

  group('кнопка', () {
    testWidgets('активна только при 12 знаках алфавита', (tester) async {
      await pumpScreen(tester, f);
      expect(submitEnabled(tester), isFalse);

      await enter(tester, 'abcd efgh jkl');
      expect(submitEnabled(tester), isFalse, reason: '11 знаков');

      await enter(tester, validInput);
      expect(submitEnabled(tester), isTrue);

      for (final bad in [
        '0bcdefghjklm',
        '1bcdefghjklm',
        'Obcdefghjklm',
        'Ibcdefghjklm',
        'абвгдежзиклм',
        'abcdefghjklı',
      ]) {
        await enter(tester, bad);
        expect(submitEnabled(tester), isFalse, reason: bad);
      }

      await enter(tester, validInput);
      expect(submitEnabled(tester), isTrue);
      await enter(tester, 'abcd efgh jkl');
      expect(submitEnabled(tester), isFalse);
    });

    testWidgets('при неполном коде нажатие ничего не отправляет', (
      tester,
    ) async {
      await pumpScreen(tester, f);
      await enter(tester, 'abcd');
      await tester.tap(submit, warnIfMissed: false);
      await tester.pump();

      verifyNever(
        () => f.api.activate(
          code: any(named: 'code'),
          deviceLabel: any(named: 'deviceLabel'),
        ),
      );
    });
  });

  group('отправка', () {
    testWidgets(
      'в activate уходит нормализованный код и название устройства; название читается до вызова',
      (tester) async {
        final events = <String>[];
        when(
          () => f.api.activate(
            code: any(named: 'code'),
            deviceLabel: any(named: 'deviceLabel'),
          ),
        ).thenAnswer((_) async {
          events.add('activate');
          return testSession;
        });
        await pumpScreen(
          tester,
          f,
          readLabel: () async {
            events.add('label');
            return deviceLabel;
          },
        );

        await submitValidCode(tester);

        expect(events, ['label', 'activate']);
        verify(() => f.api.activate(code: normalized, deviceLabel: deviceLabel))
            .called(1);
      },
    );

    testWidgets(
      'пока идёт запрос: кнопка и поле недоступны, повторное нажатие ничего не делает',
      (tester) async {
        final gate = Completer<ActivatedSession>();
        when(
          () => f.api.activate(
            code: any(named: 'code'),
            deviceLabel: any(named: 'deviceLabel'),
          ),
        ).thenAnswer((_) => gate.future);
        await pumpScreen(tester, f);
        await enter(tester, validInput);

        // два нажатия подряд, без перерисовки между ними
        await tester.tap(submit);
        await tester.tap(submit);
        await tester.pump();

        verify(
          () => f.api.activate(
            code: any(named: 'code'),
            deviceLabel: any(named: 'deviceLabel'),
          ),
        ).called(1);
        expect(submitEnabled(tester), isFalse);
        expect(tester.widget<TextField>(field).enabled, isFalse);
        expect(find.byType(MoneyLoader), findsOneWidget);
        // внутри кнопки на месте надписи индикатор 28 pt: кнопка не раздувается
        expect(tester.getSize(find.byType(MoneyLoader)).width, 28);
        expect(
          tester.getSize(find.byType(FilledButton)).height,
          lessThanOrEqualTo(56),
        );

        // нажатие по уже недоступной кнопке тоже ничего не запускает
        await tester.tap(submit, warnIfMissed: false);
        await tester.pump();
        verifyNever(
          () => f.api.activate(
            code: any(named: 'code'),
            deviceLabel: any(named: 'deviceLabel'),
          ),
        );

        gate.complete(testSession);
        await tester.pumpAndSettle();
        verifyNever(
          () => f.api.activate(
            code: any(named: 'code'),
            deviceLabel: any(named: 'deviceLabel'),
          ),
        );
      },
    );
  });

  group('исходы: текст ошибки и поле', () {
    // Ожидания записаны отдельно от кода: исход, текст под полем, очищается ли поле.
    final cases =
        <
          String,
          ({
            void Function(AuthFixture f, void Function(ApiException) throws)
            arrange,
            String? error,
            bool cleared,
          })
        >{
          'invalidCode': (
            arrange: (f, throws) => throws(const ApiUnauthorized()),
            error:
                'Код не подошёл. Проверьте код или запросите новый у поддержки',
            cleared: true,
          ),
          'rateLimited': (
            arrange: (f, throws) => throws(const ApiRateLimited()),
            error: 'Слишком много попыток, попробуйте через 15 минут',
            cleared: true,
          ),
          'networkError': (
            arrange: (f, throws) => throws(const ApiNetworkError()),
            error: 'Нет связи с сервером',
            cleared: false,
          ),
          'timeout': (
            arrange: (f, throws) => throws(const ApiTimeout()),
            error: 'Сервер не ответил. Если код не подойдёт, запросите новый',
            cleared: false,
          ),
          'serverError': (
            arrange: (f, throws) => throws(const ApiServerError(500)),
            error: 'Сервер временно недоступен, код не потрачен, попробуйте ещё раз',
            cleared: false,
          ),
          'storageFailed': (
            arrange: (f, throws) => when(() => f.tokens.write(any()))
                .thenAnswer(
                  (_) async => throw const TokenStoreException(
                    TokenStoreOperation.write,
                  ),
                ),
            error: 'Не удалось сохранить вход на телефоне. Код потрачен, запросите новый',
            cleared: true,
          ),
          'unexpected': (
            arrange: (f, throws) => throws(const ApiRejected(400)),
            error: 'Что-то пошло не так',
            cleared: false,
          ),
          'success': (arrange: (f, throws) {}, error: null, cleared: true),
        };

    test('все исходы активации охвачены', () {
      expect(
        cases.keys.toSet(),
        ActivationOutcome.values.map((o) => o.name).toSet(),
      );
    });

    for (final entry in cases.entries) {
      testWidgets(entry.key, (tester) async {
        entry.value.arrange(f, activateThrows);
        await pumpScreen(tester, f);

        await submitValidCode(tester);

        if (entry.value.error == null) {
          expect(
            find.byType(Text).evaluate().map((e) => (e.widget as Text).data),
            isNot(contains('Что-то пошло не так')),
          );
        } else {
          expect(find.text(entry.value.error!), findsOneWidget);
        }
        expect(fieldText(tester), entry.value.cleared ? '' : shown);
        expect(
          tester.widget<TextField>(field).enabled,
          isTrue,
          reason: 'после ответа поле снова доступно',
        );
        expect(find.byType(MoneyLoader), findsNothing);
      });
    }

    testWidgets('сохранённый код можно отправить повторно', (tester) async {
      var calls = 0;
      when(
        () => f.api.activate(
          code: any(named: 'code'),
          deviceLabel: any(named: 'deviceLabel'),
        ),
      ).thenAnswer((_) async {
        if (calls++ == 0) throw const ApiNetworkError();
        return testSession;
      });
      await pumpScreen(tester, f);

      await submitValidCode(tester);
      expect(find.text('Нет связи с сервером'), findsOneWidget);
      expect(submitEnabled(tester), isTrue);

      await tester.tap(submit);
      await tester.pumpAndSettle();

      expect(find.text('Нет связи с сервером'), findsNothing);
      verify(() => f.api.activate(code: normalized, deviceLabel: deviceLabel))
          .called(2);
    });

    testWidgets('ошибка пропадает, когда пользователь правит код', (
      tester,
    ) async {
      activateThrows(const ApiNetworkError());
      await pumpScreen(tester, f);
      await submitValidCode(tester);
      expect(find.text('Нет связи с сервером'), findsOneWidget);

      await enter(tester, 'abcd efgh jkl');

      expect(find.text('Нет связи с сервером'), findsNothing);
    });
  });

  group('пояснения над полем', () {
    testWidgets('нет пояснения — нет и текста', (tester) async {
      await pumpScreen(tester, f);
      expect(find.textContaining('Сессия закончилась'), findsNothing);
      expect(find.textContaining('Сервер не ответил, поэтому'), findsNothing);
    });

    testWidgets('«Сессия закончилась» показано над полем', (tester) async {
      f = AuthFixture();
      f.meThrows(const ApiUnauthorized());
      await pumpScreen(tester, f);

      final notice = find.text('Сессия закончилась, введите новый код');
      expect(notice, findsOneWidget);
      expect(
        tester.getTopLeft(notice).dy,
        lessThan(tester.getTopLeft(field).dy),
      );
    });

    testWidgets('выход без подтверждения сервера', (tester) async {
      f = AuthFixture();
      when(() => f.api.logout())
          .thenAnswer((_) async => throw const ApiNetworkError());
      final cubit = f.cubit();
      addTearDown(cubit.close);
      await cubit.startUnlocked();
      await cubit.logout();
      await tester.pumpWidget(
        BlocProvider<AuthCubit>.value(
          value: cubit,
          child: MaterialApp(
            home: CodeScreen(readLabel: () async => deviceLabel),
          ),
        ),
      );

      final notice = find.textContaining(
        'Сервер не ответил, поэтому доступ мог остаться открытым',
      );
      expect(notice, findsOneWidget);
      expect(
        tester.getTopLeft(notice).dy,
        lessThan(tester.getTopLeft(field).dy),
      );
    });

    testWidgets('токен на устройстве не стёрт', (tester) async {
      f = AuthFixture();
      when(() => f.tokens.delete()).thenAnswer(
        (_) async =>
            throw const TokenStoreException(TokenStoreOperation.delete),
      );
      final cubit = f.cubit();
      addTearDown(cubit.close);
      await cubit.startUnlocked();
      await cubit.logout();
      await tester.pumpWidget(
        BlocProvider<AuthCubit>.value(
          value: cubit,
          child: MaterialApp(
            home: CodeScreen(readLabel: () async => deviceLabel),
          ),
        ),
      );

      expect(
        find.textContaining(
          'стереть данные входа на этом устройстве не удалось',
        ),
        findsOneWidget,
      );
    });
  });

  group('успех и роутер', () {
    testWidgets('форма не падает, если после успеха роутер уже убрал экран', (
      tester,
    ) async {
      final cubit = f.cubit();
      addTearDown(cubit.close);
      await tester.pumpWidget(
        AssistantApp(
          auth: cubit,
          overview: OverviewFixture().api,
          deadlines: DeadlinesFixture().api,
          charts: ChartsFixture().api,
          clock: testClock,
          readLabel: () async => deviceLabel,
        ),
      );
      await cubit.startUnlocked();
      await tester.pumpAndSettle();
      expect(find.text('Введите код активации'), findsOneWidget);

      await submitValidCode(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('Введите код активации'), findsNothing);
      expect(
        cubit.state,
        const AuthCreatingPin(),
        reason: 'после кода активации идёт создание своего кода',
      );
      expect(find.text('Придумайте код'), findsOneWidget);
      // дальше код и «Обзор»
      await completePinSetup(cubit);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('overview-title')), findsOneWidget);
    });
  });

  group('журнал', () {
    testWidgets(
      'код не попадает в print и debugPrint ни при успехе, ни при ошибках',
      (tester) async {
        final output = await captureOutput(() async {
          for (final error in <ApiException?>[
            const ApiUnauthorized(),
            const ApiRateLimited(),
            const ApiNetworkError(),
            const ApiTimeout(),
            const ApiServerError(500),
            null,
          ]) {
            f = AuthFixture(stored: null);
            if (error != null) activateThrows(error);
            await pumpScreen(tester, f);
            await submitValidCode(tester);
          }
        });

        expect(output, isEmpty, reason: 'в вывод попало: $output');
        expect(tester.takeException(), isNull);
      },
    );
  });
}
