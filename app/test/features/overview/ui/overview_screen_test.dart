import 'dart:async';

import 'package:app/core/format/money.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/overview/bloc/overview_cubit.dart';
import 'package:app/features/overview/bloc/overview_state.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:app/features/overview/ui/overview_messages.dart';
import 'package:app/features/overview/ui/overview_screen.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/overview_fixture.dart';

final nb = String.fromCharCode(0xA0);
final date29 = 'Данные на 29$nbсентября${nb}2026';
final date28 = 'Данные на 28$nbсентября${nb}2026';
final amount = formatKopecks(150012345);

class Screen {
  Screen(this.auth, this.cubit, this.overview);

  final AuthCubit auth;
  final OverviewCubit cubit;
  final OverviewFixture overview;
}

/// Экран «Обзор» с настоящим Cubit поверх фальшивого API. [load]: запустить загрузку сразу.
Future<Screen> pumpScreen(
  WidgetTester tester,
  OverviewFixture overview, {
  AuthFixture? authFixture,
  Size size = const Size(390, 844),
  double textScale = 1.0,
  bool load = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final auth = (authFixture ?? AuthFixture()).cubit();
  addTearDown(auth.close);
  await auth.start();
  final cubit = OverviewCubit(api: overview.api);
  addTearDown(cubit.close);

  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<AuthCubit>.value(value: auth),
        BlocProvider<OverviewCubit>.value(value: cubit),
      ],
      child: MaterialApp(
        theme: ThemeData(colorSchemeSeed: Colors.indigo),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const OverviewScreen(),
      ),
    ),
  );
  if (load) {
    await cubit.load();
    await tester.pumpAndSettle();
  }
  return Screen(auth, cubit, overview);
}

Finder get retry => find.text(retryLabel);
Finder get insightSkeleton => find.byKey(const Key('insight-skeleton'));
Finder get balanceSkeleton => find.byKey(const Key('balance-skeleton'));

void main() {
  setUpAll(() => registerFallbackValue(''));

  group('шапка', () {
    testWidgets('имя клиента, отрасль и «Выйти»', (tester) async {
      await pumpScreen(tester, OverviewFixture());
      expect(find.text('ООО Ромашка'), findsOneWidget);
      expect(find.text('Розница'), findsOneWidget);
      expect(find.text('Выйти'), findsOneWidget);
    });

    testWidgets('«Выйти» уходит на сервер и стирает токен', (tester) async {
      final auth = AuthFixture();
      await pumpScreen(tester, OverviewFixture(), authFixture: auth);
      await tester.tap(find.text('Выйти'));
      await tester.pumpAndSettle();
      verify(() => auth.api.logout()).called(1);
      verify(() => auth.tokens.delete()).called(1);
    });
  });

  group('загрузка', () {
    testWidgets('обе секции показывают заглушки-блоки, цифр нет', (
      tester,
    ) async {
      final f = OverviewFixture();
      final gate = Completer<InsightCard>();
      final gate2 = Completer<BalanceSummary>();
      when(f.api.dailyInsight).thenAnswer((_) => gate.future);
      when(f.api.balance).thenAnswer((_) => gate2.future);
      final s = await pumpScreen(tester, f, load: false);
      unawaited(s.cubit.load());
      await tester.pump();

      expect(insightSkeleton, findsOneWidget);
      expect(balanceSkeleton, findsOneWidget);
      expect(find.textContaining('₽'), findsNothing);
      expect(retry, findsNothing);

      gate.complete(card());
      gate2.complete(balance());
      await tester.pumpAndSettle();
      expect(insightSkeleton, findsNothing);
      expect(balanceSkeleton, findsNothing);
    });

    testWidgets(
      'секции не ждут друг друга: баланс есть, карточка ещё грузится',
      (tester) async {
        final f = OverviewFixture();
        final gate = Completer<InsightCard>();
        when(f.api.dailyInsight).thenAnswer((_) => gate.future);
        final s = await pumpScreen(tester, f, load: false);
        unawaited(s.cubit.load());
        await tester.pumpAndSettle();

        expect(insightSkeleton, findsOneWidget);
        expect(find.text(amount), findsOneWidget);
        gate.complete(card());
        await tester.pumpAndSettle();
        expect(find.text(sampleMain), findsOneWidget);
      },
    );
  });

  group('успех и подпись свежести', () {
    testWidgets(
      'карточка, баланс и одна строка «Данные на …» при равных датах',
      (tester) async {
        await pumpScreen(tester, OverviewFixture());
        expect(find.text(sampleMain), findsOneWidget);
        expect(find.text(amount), findsOneWidget);
        expect(find.text(date29), findsOneWidget);
        expect(find.byKey(const Key('freshness')), findsOneWidget);
      },
    );

    testWidgets('разные даты: у каждой секции своя подпись, общей нет', (
      tester,
    ) async {
      final f = OverviewFixture(balanceValue: balance(asOf: sampleDayBefore));
      await pumpScreen(tester, f);
      expect(find.text(date29), findsOneWidget);
      expect(find.text(date28), findsOneWidget);
      expect(find.byKey(const Key('freshness')), findsNothing);
    });

    testWidgets('дата на границе месяца и года берётся из ответа без сдвига', (
      tester,
    ) async {
      final f = OverviewFixture(
        insight: card(asOf: dateOf('2026-12-31')),
        balanceValue: balance(asOf: dateOf('2026-12-31')),
      );
      await pumpScreen(tester, f);
      expect(find.text('Данные на 31$nbдекабря${nb}2026'), findsOneWidget);
    });
  });

  group('баланс', () {
    testWidgets('рост: знак «+», стрелка вверх, «за 30 дней»', (tester) async {
      await pumpScreen(tester, OverviewFixture());
      expect(find.text('+${formatKopecks(2500000)}'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
      expect(find.text('за 30 дней'), findsOneWidget);
    });

    testWidgets('снижение: настоящий минус, стрелка вниз', (tester) async {
      await pumpScreen(
        tester,
        OverviewFixture(balanceValue: balance(change: -1234567)),
      );
      expect(find.text(formatKopecks(-1234567)), findsOneWidget);
      expect(find.byIcon(Icons.arrow_downward), findsOneWidget);
      expect(find.textContaining('+'), findsNothing);
    });

    testWidgets('ноль: без знака, нейтральная стрелка', (tester) async {
      await pumpScreen(
        tester,
        OverviewFixture(balanceValue: balance(change: 0)),
      );
      expect(find.text(formatKopecks(0)), findsOneWidget);
      expect(find.byIcon(Icons.remove), findsOneWidget);
    });

    testWidgets('изменение null: не показывается совсем', (tester) async {
      await pumpScreen(
        tester,
        OverviewFixture(balanceValue: balance(change: null)),
      );
      expect(find.text(amount), findsOneWidget);
      expect(find.text('за 30 дней'), findsNothing);
      expect(find.byIcon(Icons.arrow_upward), findsNothing);
      expect(find.byIcon(Icons.arrow_downward), findsNothing);
      expect(find.byIcon(Icons.remove), findsNothing);
    });

    testWidgets('нулевой остаток при наличии данных — «0 ₽», это данные', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        OverviewFixture(balanceValue: balance(kopecks: 0, change: null)),
      );
      expect(find.text(formatKopecks(0)), findsOneWidget);
    });

    testWidgets('копейки показываются, когда они есть', (tester) async {
      await pumpScreen(
        tester,
        OverviewFixture(balanceValue: balance(kopecks: 123456789)),
      );
      expect(find.text('1${nb}234${nb}567,89$nb₽'), findsOneWidget);
    });
  });

  group('пусто: данных ещё нет', () {
    testWidgets('as_of null: текст вместо суммы, «0 ₽» нет нигде', (
      tester,
    ) async {
      final f = OverviewFixture(
        insight: card(
          status: InsightStatus.noData,
          variant: InsightVariant.info,
          main: 'Данных пока нет: синхронизация ещё не прошла.',
        ),
        balanceValue: const BalanceSummary.noData(),
      );
      await pumpScreen(tester, f);

      expect(find.text(noDataText), findsNWidgets(2));
      expect(find.textContaining('₽'), findsNothing);
      expect(find.textContaining('Данные на'), findsNothing);
      expect(retry, findsNothing);
    });

    testWidgets(
      'неизвестный status с as_of null — тоже пусто: main не показывается, значка «Справка» нет',
      (tester) async {
        final f = OverviewFixture(
          insight: const InsightCard(
            status: InsightStatus.unknown,
            variant: InsightVariant.info,
            main: 'Новый вид ответа без даты.',
            notes: [],
            asOf: null,
          ),
          balanceValue: const BalanceSummary.noData(),
        );
        await pumpScreen(tester, f);

        expect(find.text(noDataText), findsNWidgets(2));
        expect(find.text('Новый вид ответа без даты.'), findsNothing);
        expect(find.text('Справка'), findsNothing);
        expect(find.textContaining('₽'), findsNothing);
      },
    );

    // Тревога сервера не прячется в пустое состояние: даты нет, но текст есть, и он показан карточкой.
    for (final status in [InsightStatus.noData, InsightStatus.unknown]) {
      testWidgets(
        '${status.name}, variant=alert, as_of null: main показан карточкой без даты, не «данных ещё нет»',
        (tester) async {
          final f = OverviewFixture(
            insight: InsightCard(
              status: status,
              variant: InsightVariant.alert,
              main: 'Срочно: тревога без даты.',
              notes: const [],
              asOf: null,
            ),
            balanceValue: const BalanceSummary.noData(),
          );
          await pumpScreen(tester, f);

          expect(find.text('Срочно: тревога без даты.'), findsOneWidget);
          expect(find.text('Требует внимания'), findsOneWidget);
          expect(find.byKey(const Key('insight-card')), findsOneWidget);
          // «Данных ещё нет» остаётся только у баланса.
          expect(find.text(noDataText), findsOneWidget);
          expect(find.textContaining('Данные на'), findsNothing);
          expect(find.textContaining('₽'), findsNothing);
        },
      );
    }

    testWidgets(
      'пуст только баланс: карточка на месте, сумма не выдумывается',
      (tester) async {
        await pumpScreen(
          tester,
          OverviewFixture(balanceValue: const BalanceSummary.noData()),
        );
        expect(find.text(sampleMain), findsOneWidget);
        expect(find.text(noDataText), findsOneWidget);
        expect(find.textContaining('₽'), findsNothing);
      },
    );
  });

  group('карточка: оформление не только цветом', () {
    final cases = <String, (InsightCard, String, IconData)>{
      'alert': (
        card(
          status: InsightStatus.flag,
          variant: InsightVariant.alert,
          main: 'Дебитор не платит уже 100 дней.',
        ),
        'Требует внимания',
        Icons.warning_amber_rounded,
      ),
      'calm': (card(), 'Всё в порядке', Icons.check_circle_outline),
      'info': (
        card(
          status: InsightStatus.unknown,
          variant: InsightVariant.info,
          main: 'Что-то новое от сервера.',
        ),
        'Справка',
        Icons.info_outline,
      ),
    };
    cases.forEach((name, spec) {
      final (insight, label, icon) = spec;
      testWidgets('$name: значок и подпись «$label»', (tester) async {
        await pumpScreen(tester, OverviewFixture(insight: insight));
        final inCard = find.byKey(const Key('insight-card'));
        expect(
          find.descendant(of: inCard, matching: find.text(label)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: inCard, matching: find.byIcon(icon)),
          findsOneWidget,
        );
        expect(find.text(insight.main), findsOneWidget);
      });
    });

    testWidgets(
      'проверено не всё: отдельный значок, main целиком, не «всё в порядке»',
      (tester) async {
        const main =
            'Из проверенного ничего тревожного не найдено. Не проверялось: динамика прибыли, изменения расходов, запас хода.';
        await pumpScreen(
          tester,
          OverviewFixture(
            insight: card(
              status: InsightStatus.inconclusive,
              variant: InsightVariant.info,
              main: main,
            ),
          ),
        );
        final inCard = find.byKey(const Key('insight-card'));
        expect(
          find.descendant(of: inCard, matching: find.text('Проверено не всё')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: inCard,
            matching: find.byIcon(Icons.help_outline),
          ),
          findsOneWidget,
        );
        expect(find.text(main), findsOneWidget);
        expect(find.text('Всё в порядке'), findsNothing);
        expect(find.byIcon(Icons.check_circle_outline), findsNothing);
        expect(find.text('Справка'), findsNothing);
      },
    );

    testWidgets('проверено не всё с тревогой от сервера: обе подписи', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        OverviewFixture(
          insight: card(
            status: InsightStatus.inconclusive,
            variant: InsightVariant.alert,
            main: 'Есть отклонение. Не проверялось: запас хода.',
          ),
        ),
      );
      expect(find.text('Требует внимания'), findsOneWidget);
      expect(find.text('Проверено не всё'), findsOneWidget);
      expect(find.text('Всё в порядке'), findsNothing);
    });

    testWidgets(
      'неизвестный status: нейтральная «Справка», main показан, не «всё в порядке»',
      (tester) async {
        await pumpScreen(
          tester,
          OverviewFixture(
            insight: card(
              status: InsightStatus.unknown,
              variant: InsightVariant.info,
              main: 'Новый вид ответа.',
            ),
          ),
        );
        expect(find.text('Справка'), findsOneWidget);
        expect(find.text('Новый вид ответа.'), findsOneWidget);
        expect(find.text('Всё в порядке'), findsNothing);
        expect(find.text(noDataText), findsNothing);
      },
    );

    testWidgets('notes всегда под карточкой, по порядку', (tester) async {
      await pumpScreen(
        tester,
        OverviewFixture(
          insight: card(
            status: InsightStatus.flag,
            variant: InsightVariant.alert,
            main: 'Прогноз.',
            notes: const [
              'Это прогноз, а не факт.',
              'Долги без срока не входят.',
            ],
          ),
        ),
      );
      final cardBottom = tester
          .getBottomLeft(find.byKey(const Key('insight-card')))
          .dy;
      final first = tester.getTopLeft(find.text('Это прогноз, а не факт.')).dy;
      final second = tester
          .getTopLeft(find.text('Долги без срока не входят.'))
          .dy;
      expect(first, greaterThan(cardBottom));
      expect(second, greaterThan(first));
    });
  });

  group('ошибка секции', () {
    final failures = <SectionFailure, Object>{
      SectionFailure.network: const ApiNetworkError(),
      SectionFailure.timeout: const ApiTimeout(),
      SectionFailure.server: const ApiServerError(503),
      SectionFailure.badResponse: const ApiBadResponse(),
      SectionFailure.unexpected: StateError('сбой'),
    };

    failures.forEach((failure, error) {
      testWidgets(
        'карточка, ${failure.name}: текст и «Повторить», баланс на месте',
        (tester) async {
          final f = OverviewFixture()..insightThrows(error);
          await pumpScreen(tester, f);

          expect(find.text(failureText(failure)), findsOneWidget);
          expect(retry, findsOneWidget);
          expect(find.text(amount), findsOneWidget);
          expect(insightSkeleton, findsNothing);

          f.insightReturns(card());
          await tester.tap(retry);
          await tester.pumpAndSettle();
          expect(find.text(sampleMain), findsOneWidget);
          expect(find.text(failureText(failure)), findsNothing);
          expect(retry, findsNothing);
        },
      );

      testWidgets(
        'баланс, ${failure.name}: текст и «Повторить», карточка на месте',
        (tester) async {
          final f = OverviewFixture()..balanceThrows(error);
          await pumpScreen(tester, f);

          expect(find.text(failureText(failure)), findsOneWidget);
          expect(retry, findsOneWidget);
          expect(find.text(sampleMain), findsOneWidget);
          expect(find.textContaining('₽'), findsNothing);

          f.balanceReturns(balance());
          await tester.tap(retry);
          await tester.pumpAndSettle();
          expect(find.text(amount), findsOneWidget);
          expect(retry, findsNothing);
        },
      );
    });

    testWidgets('тексты ошибок все разные и не пустые', (tester) async {
      final texts = SectionFailure.values.map(failureText).toSet();
      expect(texts, hasLength(SectionFailure.values.length));
      expect(texts, everyElement(isNotEmpty));
    });

    testWidgets('обе секции упали: у каждой свой блок и своя кнопка', (
      tester,
    ) async {
      final f = OverviewFixture()
        ..insightThrows(const ApiNetworkError())
        ..balanceThrows(const ApiServerError(500));
      await pumpScreen(tester, f);
      expect(find.text(failureText(SectionFailure.network)), findsOneWidget);
      expect(find.text(failureText(SectionFailure.server)), findsOneWidget);
      expect(retry, findsNWidgets(2));
    });
  });

  group('429: только у карточки', () {
    testWidgets('карточка: текст без «Повторить», баланс остаётся', (
      tester,
    ) async {
      final f = OverviewFixture()..insightThrows(const ApiRateLimited());
      await pumpScreen(tester, f);

      expect(
        find.text(failureText(SectionFailure.rateLimited)),
        findsOneWidget,
      );
      expect(retry, findsNothing);
      expect(find.text(amount), findsOneWidget);
    });

    testWidgets(
      'баланс: «слишком много запросов» не показывается, обычная ошибка с «Повторить»',
      (tester) async {
        final f = OverviewFixture()..balanceThrows(const ApiRateLimited());
        await pumpScreen(tester, f);

        expect(
          find.text(failureText(SectionFailure.rateLimited)),
          findsNothing,
        );
        expect(find.text(failureText(SectionFailure.server)), findsOneWidget);
        expect(retry, findsOneWidget);
        expect(find.text(sampleMain), findsOneWidget);
      },
    );
  });

  group('обновление свайпом', () {
    testWidgets(
      'жест вниз перезапрашивает обе секции и показывает новые данные',
      (tester) async {
        final f = OverviewFixture();
        await pumpScreen(tester, f);

        f.insightReturns(card(main: 'Обновлённая карточка.'));
        f.balanceReturns(balance(kopecks: 99900, change: null));
        await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
        await tester.pumpAndSettle();

        expect(find.text('Обновлённая карточка.'), findsOneWidget);
        expect(find.text(sampleMain), findsNothing);
        expect(find.text(formatKopecks(99900)), findsOneWidget);
        verify(f.api.dailyInsight).called(2);
        verify(f.api.balance).called(2);
      },
    );

    // На телефоне список прокручивается с «пружиной» (iOS), в тестах по умолчанию без неё: проверяем оба пути.
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      for (final gesture in ['drag', 'fling']) {
        testWidgets(
          'один жест ($gesture, ${platform.name}) = один запрос карточки и один запрос баланса',
          (tester) async {
            final f = OverviewFixture();
            debugDefaultTargetPlatformOverride = platform;
            try {
              await pumpScreen(tester, f);
              clearInteractions(f.api);

              if (gesture == 'drag') {
                await tester.drag(find.byType(ListView), const Offset(0, 300));
              } else {
                await tester.fling(
                  find.byType(ListView),
                  const Offset(0, 400),
                  1000,
                );
              }
              // Пока жест не закончился и индикатор крутится, и после — лишних запросов быть не должно.
              for (var i = 0; i < 20; i++) {
                await tester.pump(const Duration(milliseconds: 100));
              }
              await tester.pumpAndSettle();

              verify(f.api.dailyInsight).called(1);
              verify(f.api.balance).called(1);
            } finally {
              debugDefaultTargetPlatformOverride = null;
            }
          },
        );
      }
    }

    testWidgets(
      'обновление не удалось: данные на экране, «Данные на …» и пометка об ошибке',
      (tester) async {
        final f = OverviewFixture();
        await pumpScreen(tester, f);

        f.insightThrows(const ApiNetworkError());
        f.balanceThrows(const ApiServerError(500));
        await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
        await tester.pumpAndSettle();

        expect(find.text(sampleMain), findsOneWidget);
        expect(find.text(amount), findsOneWidget);
        expect(find.text(date29), findsOneWidget);
        expect(find.text(staleText(SectionFailure.network)), findsOneWidget);
        expect(find.text(staleText(SectionFailure.server)), findsOneWidget);
        expect(retry, findsNWidgets(2));
      },
    );

    testWidgets('при разных датах у устаревшей секции остаётся своя подпись', (
      tester,
    ) async {
      final f = OverviewFixture(balanceValue: balance(asOf: sampleDayBefore));
      await pumpScreen(tester, f);

      f.insightThrows(const ApiNetworkError());
      await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();

      expect(find.text(date29), findsOneWidget);
      expect(find.text(date28), findsOneWidget);
      expect(find.text(staleText(SectionFailure.network)), findsOneWidget);
    });

    testWidgets(
      'устаревшая карточка с исчерпанной квотой: пометка без «Повторить»',
      (tester) async {
        final f = OverviewFixture();
        await pumpScreen(tester, f);

        f.insightThrows(const ApiRateLimited());
        await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
        await tester.pumpAndSettle();

        expect(find.text(sampleMain), findsOneWidget);
        expect(
          find.text(staleText(SectionFailure.rateLimited)),
          findsOneWidget,
        );
        expect(retry, findsNothing);
      },
    );
  });

  group('401: экран ничего не рисует', () {
    testWidgets('ни заглушек, ни ошибок, ни кнопок; шапка на месте', (
      tester,
    ) async {
      final f = OverviewFixture()
        ..insightThrows(const ApiUnauthorized())
        ..balanceThrows(const ApiUnauthorized());
      await pumpScreen(tester, f);

      expect(insightSkeleton, findsNothing);
      expect(balanceSkeleton, findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(retry, findsNothing);
      expect(find.byIcon(Icons.error_outline), findsNothing);
      expect(find.textContaining('₽'), findsNothing);
      expect(find.text('Выйти'), findsOneWidget);
    });
  });

  group('ничего не обрезается и не вылезает за край', () {
    final longWord = 'У' * 150;
    final longMain =
        '${List.filled(8, 'Очень длинное предложение карточки').join(', ')} $longWord';
    final longNote =
        'Длинная оговорка ${List.filled(6, 'про дебиторов').join(' ')} $longWord';
    final hugeBalance = 123456789012345;
    final hugeChange = -987654321098;

    for (final size in const [Size(320, 640), Size(375, 667), Size(390, 844)]) {
      for (final scale in const [1.0, 1.5, 2.0]) {
        testWidgets('${size.width.toInt()} pt, масштаб текста $scale', (
          tester,
        ) async {
          final auth = AuthFixture();
          when(() => auth.api.me()).thenAnswer(
            (_) async => ClientProfile(
              name:
                  'Общество с ограниченной ответственностью «Очень длинное название компании» $longWord',
              industry: 'Оптовая и розничная торговля строительными материалами и инструментами',
            ),
          );
          final f = OverviewFixture(
            insight: card(
              status: InsightStatus.inconclusive,
              variant: InsightVariant.alert,
              main: longMain,
              notes: [longNote, longNote],
            ),
            balanceValue: balance(kopecks: hugeBalance, change: hugeChange),
          );
          await pumpScreen(
            tester,
            f,
            authFixture: auth,
            // Высокий экран: ListView строит все блоки сразу, и проверяется весь текст, а не видимая часть.
            size: Size(size.width, 10000),
            textScale: scale,
          );

          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, size.width);
          // Суммы не переносятся по частям: уменьшаются, но остаются в одну строку.
          expectSingleLine(tester, formatKopecks(hugeBalance));
          expectSingleLine(tester, formatKopecks(hugeChange));
        });
      }
    }

    testWidgets('ошибки и пометки об устаревших данных тоже помещаются', (
      tester,
    ) async {
      final f = OverviewFixture()
        ..insightThrows(const ApiBadResponse())
        ..balanceThrows(const ApiServerError(500));
      await pumpScreen(tester, f, size: const Size(320, 10000), textScale: 2.0);
      expect(tester.takeException(), isNull);
      expectNothingClipped(tester, 320);

      f.insightReturns(card(main: longMain));
      f.balanceReturns(balance(kopecks: hugeBalance));
      await tester.tap(retry.first);
      await tester.pumpAndSettle();
      f.insightThrows(const ApiNetworkError());
      await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expectNothingClipped(tester, 320);
    });
  });
}

/// Тексты не обрезаются многоточием и не ограничены по строкам; все они по горизонтали внутри экрана.
void expectNothingClipped(WidgetTester tester, double width) {
  for (final element in find.byType(Text).evaluate()) {
    final text = element.widget as Text;
    final what = text.data ?? text.textSpan?.toPlainText() ?? '';
    final shortWhat = what.length > 40 ? '${what.substring(0, 40)}…' : what;
    expect(text.maxLines, isNull, reason: 'maxLines у «$shortWhat»');
    expect(
      text.overflow == null || text.overflow == TextOverflow.clip,
      isTrue,
      reason: 'overflow у «$shortWhat»',
    );
    // Прямоугольник с учётом преобразований предков (FittedBox уменьшает сумму, а не обрезает её).
    final box = element.renderObject! as RenderBox;
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    expect(
      rect.left,
      greaterThanOrEqualTo(-0.5),
      reason: '«$shortWhat» левее экрана',
    );
    expect(
      rect.right,
      lessThanOrEqualTo(width + 0.5),
      reason: '«$shortWhat» правее экрана: ${rect.right} > $width',
    );
  }
}

/// Текст помещён в одну строку (сумма не разорвана переносом посреди числа).
void expectSingleLine(WidgetTester tester, String text) {
  final paragraph =
      find
              .descendant(of: find.text(text), matching: find.byType(RichText))
              .evaluate()
              .single
              .renderObject!
          as RenderParagraph;
  final oneLine = paragraph.getFullHeightForCaret(
    const TextPosition(offset: 0),
  );
  expect(
    paragraph.size.height,
    lessThanOrEqualTo(oneLine + 0.5),
    reason: 'сумма «$text» разорвана переносом',
  );
}
