import 'dart:async';

import 'package:app/app/pull_to_refresh.dart';
import 'package:app/app/money_loader.dart';
import 'package:app/core/format/money.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/overview/bloc/overview_cubit.dart';
import 'package:app/features/overview/bloc/overview_state.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/overview/data/highlights_models.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:app/features/overview/ui/insight_view.dart';
import 'package:app/features/overview/ui/overview_messages.dart';
import 'package:app/app/brand/hero_stage.dart' show CascadeItem;
import 'package:app/features/overview/ui/overview_screen.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:app/app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app/core/time/app_clock.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/clock_fixture.dart';
import '../../../support/overview_fixture.dart';
import '../../../support/scroll_checks.dart';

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
  AppClock? clock,
  String? companyName,
  Widget? controlCard,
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
    RepositoryProvider<AppClock>.value(
      value: clock ?? testClock,
      child: MultiBlocProvider(
        providers: [
          BlocProvider<AuthCubit>.value(value: auth),
          BlocProvider<OverviewCubit>.value(value: cubit),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: OverviewScreen(
            companyName: companyName,
            controlCard: controlCard,
          ),
        ),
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
  withdrawalsOnOverviewTests();
  controlSlotTests();
  setUpAll(() => registerFallbackValue(''));

  group('шапка', () {
    testWidgets('заголовок «Обзор»; названия клиента и «Выйти» нет', (
      tester,
    ) async {
      await pumpScreen(tester, OverviewFixture());
      expect(find.byKey(const Key('overview-title')), findsOneWidget);
      expect(find.text('ООО Ромашка'), findsNothing);
      expect(find.text('Розница'), findsNothing);
      expect(find.text('Выйти'), findsNothing);
    });
  });

  group('прокрутка', () {
    testWidgets(
      'iOS (с отскоком): данные загружены, листаем вниз до конца и назад — ни заглушки, ни индикатора, ни новых запросов',
      (tester) async {
        await onIos(() async {
          final f = OverviewFixture();
          // 380 pt: карточка компании наверху занимает место, а в окне должен остаться и баланс, и запас для прокрутки
          await pumpScreen(tester, f, size: const Size(390, 380));
          await scrollDownAndBackWithoutLoading(tester, apis: [f.api]);
          expect(find.text(amount), findsOneWidget);
        });
      },
    );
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

    // «Данные на …» не дублируется: дату называет шапка карточки, отдельной строки под ней нет
    HighlightTile dateTile(String id) => HighlightTile(
      id: id,
      value: '1\u00a0₽',
      caption: 'подпись',
      tone: HighlightTone.neutral,
      target: HighlightTarget.profit,
    );

    testWidgets(
      'в шапке карточки есть дата: отдельной строки свежести нет, дата одна',
      (tester) async {
        final highlights = Highlights(
          asOf: CalendarDate(2026, 9, 29),
          tiles: [dateTile('a'), dateTile('b')],
        );
        await pumpScreen(tester, OverviewFixture(highlightsValue: highlights));
        expect(find.byKey(const Key('hero-date')), findsOneWidget);
        expect(find.byKey(const Key('freshness')), findsNothing);
        expect(find.text(date29), findsOneWidget);
      },
    );

    testWidgets('у карточки нет плиток и даты: строка свежести остаётся', (
      tester,
    ) async {
      await pumpScreen(tester, OverviewFixture());
      expect(find.byKey(const Key('hero-date')), findsNothing);
      expect(find.byKey(const Key('freshness')), findsOneWidget);
    });

    testWidgets(
      'даты карточки и разделов разные: строка свежести остаётся, у каждой даты свой смысл',
      (tester) async {
        final highlights = Highlights(
          asOf: CalendarDate(2026, 9, 28),
          tiles: [dateTile('a'), dateTile('b')],
        );
        await pumpScreen(tester, OverviewFixture(highlightsValue: highlights));
        expect(find.byKey(const Key('hero-date')), findsOneWidget);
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

    // Без даты карточка не пропадает: подпись «Данные на …» опускается, остальное показано.
    final noDate = <String, (InsightStatus, InsightVariant, String)>{
      'flag': (InsightStatus.flag, InsightVariant.alert, 'Требует внимания'),
      'inconclusive': (
        InsightStatus.inconclusive,
        InsightVariant.info,
        'Проверено не всё',
      ),
      'неизвестный status': (
        InsightStatus.unknown,
        InsightVariant.info,
        'Справка',
      ),
    };
    noDate.forEach((name, spec) {
      testWidgets(
        '$name с as_of null: карточка без даты, main и остальные флаги показаны, не «данных ещё нет»',
        (tester) async {
          final f = OverviewFixture(
            insight: InsightCard(
              status: spec.$1,
              variant: spec.$2,
              main: 'Текст без даты.',
              notes: const [],
              asOf: null,
              others: const ['Остальной флаг без даты.'],
            ),
            balanceValue: const BalanceSummary.noData(),
          );
          await pumpScreen(tester, f);

          expect(find.text('Текст без даты.'), findsOneWidget);
          expect(find.text(spec.$3), findsOneWidget);
          expect(find.text('Остальной флаг без даты.'), findsOneWidget);
          expect(find.byKey(const Key('insight-card')), findsOneWidget);
          // «Данных ещё нет» остаётся только у баланса.
          expect(find.text(noDataText), findsOneWidget);
          expect(find.textContaining('Данные на'), findsNothing);
        },
      );
    });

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
      'пока идёт обновление, сверху кружок с индикатором (потянуть для обновления), с ответом он исчезает',
      (tester) async {
        final f = OverviewFixture();
        await pumpScreen(tester, f);
        expect(find.byKey(const Key('pull-refresh-loader')), findsNothing);
        final pending = Completer<InsightCard>();
        when(f.api.dailyInsight).thenAnswer((_) => pending.future);
        await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byKey(const Key('pull-refresh-loader')), findsOneWidget);
        expect(find.byType(PullToRefresh), findsOneWidget);
        pending.complete(card());
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pull-refresh-loader')), findsNothing);
      },
    );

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
      expect(find.byType(MoneyLoader), findsNothing);
      expect(retry, findsNothing);
      expect(find.byIcon(Icons.error_outline), findsNothing);
      expect(find.textContaining('₽'), findsNothing);
      expect(find.byKey(const Key('overview-title')), findsOneWidget);
    });
  });

  group('остальные флаги (others)', () {
    const headingKey = Key('others-heading');
    Finder tile(int i) => find.byKey(Key('other-$i'));
    final unreadableTile = find.byKey(const Key('others-unreadable'));

    InsightCard flagCard({
      List<String> others = const [],
      bool unreadable = false,
      List<String> notes = const [],
    }) => card(
      status: InsightStatus.flag,
      variant: InsightVariant.alert,
      main: 'Главное.',
      notes: notes,
      others: others,
      othersUnreadable: unreadable,
    );

    testWidgets(
      'строки в порядке сервера под карточкой и оговорками; у каждой строки значок и текст, у заголовка значка нет (макет)',
      (tester) async {
        await pumpScreen(
          tester,
          OverviewFixture(
            insight: flagCard(
              notes: const ['Оговорка.'],
              others: const ['Первая.', 'Вторая.', 'Третья.'],
            ),
          ),
        );

        expect(find.text(othersHeading), findsOneWidget);
        // Заголовок без числа и помечен как заголовок для чтения с экрана.
        expect(othersHeading, isNot(matches(RegExp(r'\d'))));
        expect(
          tester.widget<Semantics>(find.byKey(headingKey)).properties.header,
          isTrue,
        );
        expect(
          find.descendant(
            of: find.byKey(headingKey),
            matching: find.byType(Icon),
          ),
          findsNothing,
        );

        final ys = [
          tester.getBottomLeft(find.byKey(const Key('insight-card'))).dy,
          tester.getTopLeft(find.text('Оговорка.')).dy,
          tester.getTopLeft(find.byKey(headingKey)).dy,
          for (final t in ['Первая.', 'Вторая.', 'Третья.'])
            tester.getTopLeft(find.text(t)).dy,
        ];
        for (var i = 1; i < ys.length; i++) {
          expect(ys[i], greaterThan(ys[i - 1]), reason: 'позиция $i: $ys');
        }
        // У каждой строки значок рядом с текстом.
        for (var i = 0; i < 3; i++) {
          expect(
            find.descendant(of: tile(i), matching: find.byType(Icon)),
            findsOneWidget,
            reason: 'строка $i',
          );
        }
        expect(tile(3), findsNothing);
        expect(unreadableTile, findsNothing);
      },
    );

    testWidgets('рамка нейтральная, цветом отмечен только значок', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        OverviewFixture(
          insight: flagCard(others: const ['Первая.', 'Вторая.']),
        ),
      );
      final scheme = Theme.of(tester.element(tile(0))).colorScheme;
      // Одна карточка на весь блок: белая, с обычной рамкой; у строки своей рамки нет, только линия сверху.
      final card =
          tester
                  .widget<Container>(find.byKey(const Key('others-card')))
                  .decoration!
              as BoxDecoration;
      expect(card.color, scheme.surface);
      expect((card.border! as Border).top.color, scheme.outlineVariant);
      expect(card.borderRadius, BorderRadius.circular(cardRadius));
      for (var i = 0; i < 2; i++) {
        final row =
            tester
                    .widget<Container>(
                      find
                          .descendant(
                            of: tile(i),
                            matching: find.byType(Container),
                          )
                          .first,
                    )
                    .decoration!
                as BoxDecoration;
        expect(row.color, isNull, reason: 'у строки нет своей заливки');
        final border = row.border! as Border;
        expect(border.top.color, scheme.outlineVariant);
        expect(border.bottom, BorderSide.none);
        expect(border.left, BorderSide.none);
        expect(border.right, BorderSide.none);
      }
      final icon = tester.widget<Icon>(
        find.descendant(of: tile(0), matching: find.byType(Icon)),
      );
      expect(icon.color, InsightLook.alertForeground(scheme));
    });

    // Тона у строки нет, поэтому её нельзя скрывать по status или variant карточки.
    final shown = <String, (InsightStatus, InsightVariant)>{
      'flag/alert': (InsightStatus.flag, InsightVariant.alert),
      'inconclusive/info': (InsightStatus.inconclusive, InsightVariant.info),
      'unknown/info': (InsightStatus.unknown, InsightVariant.info),
      'all_clear/calm': (InsightStatus.allClear, InsightVariant.calm),
    };
    shown.forEach((name, pair) {
      testWidgets('показаны при $name', (tester) async {
        await pumpScreen(
          tester,
          OverviewFixture(
            insight: card(
              status: pair.$1,
              variant: pair.$2,
              others: const ['Первая.', 'Вторая.'],
            ),
          ),
        );
        expect(find.text(othersHeading), findsOneWidget);
        expect(find.text('Первая.'), findsOneWidget);
        expect(find.text('Вторая.'), findsOneWidget);
      });
    });

    testWidgets(
      'пустой список: ни заголовка, ни рамок, ни строки о нечитаемом',
      (tester) async {
        await pumpScreen(tester, OverviewFixture(insight: flagCard()));
        expect(find.text('Главное.'), findsOneWidget);
        expect(find.text(othersHeading), findsNothing);
        expect(find.byKey(headingKey), findsNothing);
        expect(tile(0), findsNothing);
        expect(unreadableTile, findsNothing);
        expect(find.text(othersUnreadableText), findsNothing);
      },
    );

    for (final status in [InsightStatus.noData, InsightStatus.unknown]) {
      testWidgets(
        '${status.name} без даты, но с others: не «данных ещё нет», главный текст и строки показаны',
        (tester) async {
          await pumpScreen(
            tester,
            OverviewFixture(
              insight: InsightCard(
                status: status,
                variant: InsightVariant.info,
                main: 'Текст без даты.',
                notes: const [],
                asOf: null,
                others: const ['Строка без даты.'],
              ),
              balanceValue: const BalanceSummary.noData(),
            ),
          );
          expect(find.text('Текст без даты.'), findsOneWidget);
          expect(find.text('Строка без даты.'), findsOneWidget);
          // «Данных ещё нет» остаётся только у баланса.
          expect(find.text(noDataText), findsOneWidget);
        },
      );
    }

    testWidgets(
      'нечитаемый others без даты тоже не прячется в пустое состояние',
      (tester) async {
        await pumpScreen(
          tester,
          OverviewFixture(
            insight: const InsightCard(
              status: InsightStatus.noData,
              variant: InsightVariant.info,
              main: 'Текст без даты.',
              notes: [],
              asOf: null,
              othersUnreadable: true,
            ),
            balanceValue: const BalanceSummary.noData(),
          ),
        );
        expect(find.text('Текст без даты.'), findsOneWidget);
        expect(find.text(othersUnreadableText), findsOneWidget);
        expect(find.text(noDataText), findsOneWidget);
      },
    );

    testWidgets(
      'нечитаемое при пустом списке: строка о нём без заголовка, главная тревога на месте',
      (tester) async {
        await pumpScreen(
          tester,
          OverviewFixture(insight: flagCard(unreadable: true)),
        );
        expect(find.text('Главное.'), findsOneWidget);
        expect(find.text('Требует внимания'), findsOneWidget);
        expect(unreadableTile, findsOneWidget);
        expect(find.text(othersUnreadableText), findsOneWidget);
        expect(find.text(othersHeading), findsNothing);
        expect(
          find.descendant(of: unreadableTile, matching: find.byType(Icon)),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'нечитаемое вместе со строками: заголовок, строки, затем строка о нечитаемом',
      (tester) async {
        await pumpScreen(
          tester,
          OverviewFixture(
            insight: flagCard(others: const ['Первая.'], unreadable: true),
          ),
        );
        final heading = tester.getTopLeft(find.byKey(headingKey)).dy;
        final first = tester.getTopLeft(find.text('Первая.')).dy;
        final last = tester.getTopLeft(find.text(othersUnreadableText)).dy;
        expect(first, greaterThan(heading));
        expect(last, greaterThan(first));
      },
    );

    testWidgets('30 строк: показаны все, по порядку, ничего не свёрнуто', (
      tester,
    ) async {
      final texts = [for (var i = 1; i <= 30; i++) 'Строка номер $i.'];
      await pumpScreen(
        tester,
        OverviewFixture(insight: flagCard(others: texts)),
        // Высокий экран: ListView строит все блоки сразу.
        size: const Size(390, 10000),
      );
      expect(find.text(othersHeading), findsOneWidget);
      for (var i = 0; i < 30; i++) {
        expect(tile(i), findsOneWidget, reason: 'строка $i');
        expect(find.text(texts[i]), findsOneWidget, reason: texts[i]);
      }
      expect(tile(30), findsNothing);
      var previous = -1.0;
      for (final t in texts) {
        final y = tester.getTopLeft(find.text(t)).dy;
        expect(y, greaterThan(previous), reason: t);
        previous = y;
      }
      // Нет кнопок «показать ещё» и «свернуть».
      expect(find.byType(TextButton), findsNothing);
      expect(find.textContaining('ещё'), findsNothing);
    });

    group('крупный шрифт: ничего не обрезается', () {
      final longWord = 'У' * 150;
      final texts = [
        'Дебитор ООО «Очень длинное название контрагента» $longWord не платит уже 100 дней — просрочено 640 тыс. ₽.',
        'Расходы по статье «Аренда» уже 240 тыс. ₽ — на 33% больше, чем за весь прошлый месяц (180 тыс. ₽).',
        'Денег на счёте хватит примерно на 21 день при нынешних расходах.',
        longWord,
        'Прибыль снижается 4 месяца подряд: с 432 тыс. ₽ в апреле до 343 тыс. ₽ в августе.',
      ];
      for (final size in const [Size(320, 640), Size(390, 844)]) {
        for (final scale in const [1.0, 2.0, 3.5]) {
          testWidgets('${size.width.toInt()} pt, масштаб текста $scale', (
            tester,
          ) async {
            await pumpScreen(
              tester,
              OverviewFixture(
                insight: flagCard(others: texts, unreadable: true),
              ),
              size: Size(size.width, 20000),
              textScale: scale,
            );
            expect(tester.takeException(), isNull);
            expectNothingClipped(tester, size.width);
            for (final t in [...texts, othersUnreadableText, othersHeading]) {
              final paragraph =
                  find
                          .descendant(
                            of: find.text(t),
                            matching: find.byType(RichText),
                          )
                          .evaluate()
                          .single
                          .renderObject!
                      as RenderParagraph;
              final what = t.length > 40 ? t.substring(0, 40) : t;
              expect(
                paragraph.didExceedMaxLines,
                isFalse,
                reason: 'обрезан «$what»',
              );
              // Текст получил всю высоту, которая ему нужна: не вылезает вниз на соседнюю рамку.
              expect(
                paragraph.getMaxIntrinsicHeight(paragraph.size.width),
                lessThanOrEqualTo(paragraph.size.height + 0.5),
                reason: 'не хватило высоты «$what»',
              );
            }
            // Рамки идут друг под другом и не налезают одна на другую.
            final tiles = [
              for (var i = 0; i < texts.length; i++) tile(i),
              unreadableTile,
            ];
            for (var i = 1; i < tiles.length; i++) {
              expect(
                tester.getTopLeft(tiles[i]).dy,
                greaterThanOrEqualTo(tester.getBottomLeft(tiles[i - 1]).dy),
                reason: 'рамка $i налезает на предыдущую',
              );
            }
          });
        }
      }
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

  group('карточка компании на экране: ничего не обрезается и не вылезает за край', () {
    final longName =
        'ООО «Торгово-промышленная компания Северо-Западный ресурс» ${'У' * 20}';
    final tiles = [
      const HighlightTile(
        id: 'runway',
        value: '21\u00a0день',
        caption:
            'хватит денег при нынешних расходах и платежах на месяц вперёд',
        tone: HighlightTone.attention,
        target: HighlightTarget.balance,
      ),
      const HighlightTile(
        id: 'overdue_receivables',
        value: '920\u00a0тыс.\u00a0₽',
        caption: 'просрочено, 3\u00a0должника',
        tone: HighlightTone.alert,
        target: HighlightTarget.receivables,
      ),
      const HighlightTile(
        id: 'balance',
        value: '\u2212123\u00a0456\u00a0789\u00a0012\u00a0₽',
        caption: 'на счёте',
        target: HighlightTarget.balance,
        trend: HighlightTrend(
          direction: HighlightDirection.down,
          text: '\u22128% за 30\u00a0дн., это заметно меньше прошлого месяца',
        ),
      ),
      const HighlightTile(
        id: 'income_7d',
        value: '620\u00a0тыс.\u00a0₽',
        caption: 'поступило за 7\u00a0дней',
        target: HighlightTarget.profit,
      ),
    ];

    for (final width in const [320.0, 375.0, 390.0]) {
      for (final scale in const [1.0, 2.0, 3.1176]) {
        testWidgets('${width.toInt()} pt, масштаб текста $scale', (
          tester,
        ) async {
          await pumpScreen(
            tester,
            OverviewFixture(
              highlightsValue: Highlights(
                asOf: CalendarDate(2026, 9, 29),
                tiles: tiles,
              ),
            ),
            companyName: longName,
            size: Size(width, 10000),
            textScale: scale,
          );
          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('hero-tile-runway')), findsOneWidget);
          expect(find.byKey(const Key('hero-date')), findsOneWidget);
          expectNothingClipped(tester, width);
        });
      }
    }
  });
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

// Строка «Изъято из кассы» на «Обзоре» (docs/design/cash-withdrawals.md): есть только когда сервер прислал `withdrawals`,
// лежит под карточкой компании, нажатие ведёт в «Остаток»; при масштабах 1,0 / 2,0 / 3,1 ничего не обрезано.
void withdrawalsOnOverviewTests() {
  group('строка «Изъято из кассы»', () {
    const line = WithdrawalsLine(
      headline: 'Изъято из кассы за 3 месяца: 550 тыс. ₽',
      explanation: 'Прибыль и остаток различаются: часть выручки поступила в кассу и в остаток на счетах не вошла.',
    );
    const tiles = [
      HighlightTile(
        id: 'balance',
        value: '1 200 000 ₽',
        caption: 'на счёте',
        target: HighlightTarget.balance,
      ),
      HighlightTile(
        id: 'income_7d',
        value: '620 тыс. ₽',
        caption: 'поступило за 7 дней',
        target: HighlightTarget.profit,
      ),
    ];

    testWidgets('без withdrawals строки нет', (tester) async {
      await pumpScreen(
        tester,
        OverviewFixture(
          highlightsValue: Highlights(
            asOf: CalendarDate(2026, 9, 29),
            tiles: tiles,
          ),
        ),
      );
      expect(find.byKey(const Key('withdrawals-line')), findsNothing);
    });

    for (final scale in const [1.0, 2.0, 3.1176]) {
      testWidgets(
        'со строкой, масштаб $scale: под карточкой, ничего не обрезано',
        (tester) async {
          await pumpScreen(
            tester,
            OverviewFixture(
              highlightsValue: Highlights(
                asOf: CalendarDate(2026, 9, 29),
                tiles: tiles,
                withdrawals: line,
              ),
            ),
            size: const Size(320, 10000),
            textScale: scale,
          );
          expect(tester.takeException(), isNull);
          final row = find.byKey(const Key('withdrawals-line'));
          expect(row, findsOneWidget);
          expect(find.text(line.headline), findsOneWidget);
          expect(
            tester.getTopLeft(row).dy,
            greaterThan(
              tester.getBottomLeft(find.byKey(const Key('hero-card'))).dy,
            ),
          );
          expectNothingClipped(tester, 320);
        },
      );
    }
  });
}

// Слот карточки «Контроль учёта» в расписании проявления блоков «Обзора» (docs: приветствие): у карточки свой индекс, блоки ниже сдвинуты
// на один слот; без карточки расписание прежнее.
void controlSlotTests() {
  List<int> indices(WidgetTester tester) => [
    for (final w in tester.widgetList<CascadeItem>(find.byType(CascadeItem)))
      w.index,
  ];

  testWidgets(
    'без карточки индексы прежние: заголовок 0, дата 1, карточка дня 2, баланс 3',
    (tester) async {
      await pumpScreen(tester, OverviewFixture());
      expect(indices(tester), [0, 1, 2, 3]);
    },
  );

  testWidgets('с карточкой свой слот 2, карточка дня 3, баланс 4', (
    tester,
  ) async {
    await pumpScreen(
      tester,
      OverviewFixture(),
      controlCard: const SizedBox(key: Key('card-stub'), height: 40),
    );
    expect(indices(tester), [0, 1, 2, 3, 4]);
    final card = tester.widget<CascadeItem>(
      find.ancestor(
        of: find.byKey(const Key('card-stub')),
        matching: find.byType(CascadeItem),
      ),
    );
    expect(card.index, controlSlot);
  });

  test('слоты расписания идут подряд: карточка проявляется раньше следующих блоков и после плиток', () {
    final times = [for (var i = 0; i <= 4; i++) CascadeItem.progress(i, 0.5)];
    for (var i = 2; i < times.length; i++) {
      expect(
        times[i],
        lessThanOrEqualTo(times[i - 1]),
        reason: 'слот $i не должен начинаться раньше слота ${i - 1}',
      );
    }
    expect(controlSlot, 2);
  });
}
