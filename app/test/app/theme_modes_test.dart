import 'dart:async';

import 'package:app/app/app.dart';
import 'package:app/app/money_loader.dart';
import 'package:app/app/pull_to_refresh.dart';
import 'package:app/app/router.dart'
    show
        moneyPath,
        forecastDetailPath,
        moneyFlowPath,
        taxPath,
        taxUsnPath,
        taxCalendarPath,
        storesPath,
        storePath,
        employeesPath;
import 'package:app/app/theme.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/chat/bloc/chat_cubit.dart';
import 'package:app/features/chat/ui/chat_screen.dart';
import 'package:app/features/deadlines/data/deadlines_models.dart';
import 'package:app/features/overview/data/highlights_models.dart';
import 'package:app/features/money/data/money_api.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:app/features/subscription/data/subscription_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/charts_fixture.dart';
import '../support/chat_fixture.dart';
import '../support/clock_fixture.dart';
import '../support/deadlines_fixture.dart';
import '../support/control_fixture.dart';
import '../support/expenses_fixture.dart';
import '../support/logout_helpers.dart';
import '../support/overview_fixture.dart';
import '../support/debts_fixture.dart';
import '../support/roboto.dart';
import '../support/money_fixture.dart';
import '../support/stores_fixture.dart';
import '../support/tax_fixture.dart';

import 'package:app/features/stores/data/stores_api.dart';

import 'package:app/features/messages/data/messages_api.dart';
import 'package:app/features/tax/data/tax_api.dart';

import '../support/settings_fixture.dart';
import '../support/theme_audit.dart';
import '../support/wcag.dart';
import 'chart_details_flow_test.dart' show openDetail;
import 'shell_test.dart' show openTab, pumpShell;

// Ключевые экраны в обеих темах через платформенную тему (`platformBrightnessTestValue`), как это делает телефон: система переключает
// тему, приложение следует за ней. Для каждого экрана: старт в одной теме, проверка (тема, фон, контраст всего текста, цвета
// только из палитры), переключение на другую тему на ходу и та же проверка, возврат. При смене темы раскладка и дерево семантики
// не меняются ни на пиксель и ни на подпись: тема перекрашивает, но не перекладывает и не переименовывает.

class Scenario {
  const Scenario(this.name, this.setup, {this.hasText = true});

  final String name;

  /// На экране есть текст (у заставки только индикатор).
  final bool hasText;
  final Future<void> Function(WidgetTester tester, Brightness start) setup;
}

void _startIn(WidgetTester tester, Brightness b) {
  tester.platformDispatcher.platformBrightnessTestValue = b;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
}

Future<void> _shell(
  WidgetTester tester,
  Brightness start, {
  AuthFixture? auth,
  OverviewFixture? overview,
  DeadlinesFixture? deadlines,
  ChartsFixture? charts,
  ChatFixture? chat,
  ExpensesFixture? expenses,
  ControlFixture? control,
  SettingsFixture? settingsApi,
  DebtsFixture? debts,
  MoneyApi? money,
  TaxApi? tax,
  MessagesApi? messages,
  StoresApi? stores,
  bool stale = false,
  String? tab,
}) async {
  _startIn(tester, start);
  await pumpShell(
    tester,
    authFixture: auth,
    overview: overview,
    deadlines: deadlines,
    charts: charts,
    chat: chat,
    expenses: expenses,
    control: control,
    settingsFixture: settingsApi,
    debts: debts,
    money: money,
    tax: tax,
    messages: messages,
    stores: stores,
    clock: stale ? clockDaysAfterFixtureData(10) : null,
  );
  if (tab != null) await openTab(tester, tab);
}

/// Прокручивает ленивый список настроек до строки [key] и ждёт конца прокрутки.
Future<void> _reveal(WidgetTester t, String key) async {
  await t.scrollUntilVisible(
    find.byKey(Key(key)),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await t.ensureVisible(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

/// Экран «нет связи»: идёт по палитре темы, поэтому на нём проверяется следование за системной темой.
Future<void> _themedApp(WidgetTester tester, Brightness start) =>
    _app(tester, start, AuthFixture()..meThrows(const ApiNetworkError()));

Future<void> _app(
  WidgetTester tester,
  Brightness start,
  AuthFixture f, {
  bool startSession = true,
}) async {
  _startIn(tester, start);
  final cubit = f.cubit();
  addTearDown(cubit.close);
  await tester.pumpWidget(
    AssistantApp(
      auth: cubit,
      overview: OverviewFixture().api,
      deadlines: DeadlinesFixture().api,
      charts: ChartsFixture().api,
      clock: testClock,
      readLabel: () async => 'тестовый телефон',
    ),
  );
  if (startSession) await cubit.start();
  await tester.pumpAndSettle();
}

final List<Scenario> scenarios = [
  // Вход, заставка и экраны своего кода (создание, повтор, предложение Face ID, ввод) в этот список не входят: они всегда
  // фирменные и от темы не зависят (`code_screen_brand_test.dart`, `splash_screen_test.dart`, `pin_screens_test.dart`).
  Scenario('нет связи', (t, b) {
    final f = AuthFixture()..meThrows(const ApiNetworkError());
    return _app(t, b, f);
  }),
  Scenario('оплата истекла', (t, b) async {
    final f = AuthFixture();
    when(() => f.api.me())
        .thenAnswer((_) async => profileWith(SubscriptionStatus.expired));
    await _app(t, b, f);
    expect(find.byKey(const Key('expired-title')), findsOneWidget);
  }),
  Scenario(
    'обзор: тревога',
    (t, b) => _shell(
      t,
      b,
      overview: OverviewFixture(
        insight: card(
          status: InsightStatus.flag,
          variant: InsightVariant.alert,
          main: 'Расходы на аренду выросли на 18% за три месяца.',
          others: const ['Остаток покрывает 12 дней платежей.'],
        ),
      ),
    ),
  ),
  Scenario('обзор: всё в порядке', (t, b) => _shell(t, b)),
  Scenario(
    'обзор: данные устарели (плашка)',
    (t, b) => _shell(t, b, stale: true),
  ),
  Scenario('обзор: загрузка (скелетон)', (t, b) {
    final o = OverviewFixture();
    when(o.api.dailyInsight).thenAnswer((_) => Completer<InsightCard>().future);
    when(o.api.balance).thenAnswer((_) => Completer<BalanceSummary>().future);
    when(o.api.highlights).thenAnswer((_) => Completer<Highlights>().future);
    return _shell(t, b, overview: o);
  }),
  Scenario(
    'обзор: карточка компании с плитками',
    (t, b) => _shell(
      t,
      b,
      overview: OverviewFixture(
        highlightsValue: Highlights(
          asOf: CalendarDate(2026, 11, 14),
          tiles: const [
            HighlightTile(
              id: 'balance',
              value: '1 200 000 ₽',
              caption: 'на счёте',
              target: HighlightTarget.balance,
              trend: HighlightTrend(
                direction: HighlightDirection.up,
                text: '+8% за 30 дн.',
              ),
            ),
            HighlightTile(
              id: 'overdue_receivables',
              value: '340 000 ₽',
              caption: 'просрочено',
              tone: HighlightTone.alert,
              target: HighlightTarget.receivables,
            ),
            HighlightTile(
              id: 'next_deadline',
              value: '5 дней',
              caption: 'до платежа',
              tone: HighlightTone.attention,
              target: HighlightTarget.deadlines,
            ),
            HighlightTile(
              id: 'profit_month',
              value: '410 000 ₽',
              caption: 'прибыль за месяц',
              target: HighlightTarget.profit,
            ),
          ],
        ),
      ),
    ),
  ),
  Scenario(
    'обзор: строка «Изъято из кассы»',
    (t, b) => _shell(
      t,
      b,
      overview: OverviewFixture(
        highlightsValue: Highlights(
          asOf: CalendarDate(2026, 11, 14),
          tiles: const [
            HighlightTile(
              id: 'balance',
              value: '1 200 000 ₽',
              caption: 'на счёте',
              target: HighlightTarget.balance,
            ),
            HighlightTile(
              id: 'profit_month',
              value: '410 000 ₽',
              caption: 'прибыль за месяц',
              target: HighlightTarget.profit,
            ),
          ],
          withdrawals: const WithdrawalsLine(
            headline: 'Изъято из кассы за 3\u00A0месяца: 550\u00A0тыс.\u00A0₽',
            explanation: 'Прибыль и остаток различаются: часть выручки поступила в кассу и в остаток на счетах не вошла.',
          ),
        ),
      ),
    ),
  ),
  Scenario('обзор: ошибка секции', (t, b) {
    final o = OverviewFixture()..insightThrows(const ApiNetworkError());
    return _shell(t, b, overview: o);
  }),
  Scenario('графики', (t, b) => _shell(t, b, tab: 'Графики')),
  Scenario(
    'ИИ: пустой чат',
    (t, b) => _shell(t, b, tab: 'ИИ', chat: ChatFixture()),
  ),
  Scenario('ИИ: вопрос и ответ', (t, b) async {
    await _shell(t, b, tab: 'ИИ', chat: ChatFixture());
    t
        .element(find.byType(ChatScreen))
        .read<ChatCubit>()
        .sendQuestion('Сколько на счетах?');
    await t.pumpAndSettle();
  }),
  Scenario('ИИ: нет связи', (t, b) async {
    await _shell(
      t,
      b,
      tab: 'ИИ',
      chat: ChatFixture()..throws(const ApiNetworkError()),
    );
    t
        .element(find.byType(ChatScreen))
        .read<ChatCubit>()
        .sendQuestion('Сколько на счетах?');
    await t.pumpAndSettle();
  }),
  Scenario('расходы: кольцо, плашка, список', (t, b) async {
    await _shell(t, b, tab: 'Ещё', expenses: ExpensesFixture());
    await t.tap(find.byKey(const Key('open-expenses')));
    await t.pumpAndSettle();
  }),
  Scenario('расходы: статья по поставщикам', (t, b) async {
    await _shell(t, b, tab: 'Ещё', expenses: ExpensesFixture());
    await t.tap(find.byKey(const Key('open-expenses')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('category-Аренда')));
    await t.pumpAndSettle();
  }),
  Scenario('расходы: требует проверки', (t, b) async {
    await _shell(t, b, tab: 'Ещё', expenses: ExpensesFixture());
    await t.tap(find.byKey(const Key('open-expenses')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('expenses-plaque')));
    await t.pumpAndSettle();
  }),
  Scenario(
    'обзор: карточка «Контроль учёта»',
    (t, b) => _shell(t, b, control: ControlFixture()),
  ),
  Scenario('контроль: список находок', (t, b) async {
    await _shell(t, b, tab: 'Ещё', control: ControlFixture());
    await t.tap(find.byKey(const Key('open-control')));
    await t.pumpAndSettle();
  }),
  Scenario('контроль: всё в порядке', (t, b) async {
    final f = ControlFixture()..listReturns(sampleList(empty: true));
    await _shell(t, b, tab: 'Ещё', control: f);
    await t.tap(find.byKey(const Key('open-control')));
    await t.pumpAndSettle();
  }),
  Scenario('контроль: находка', (t, b) async {
    await _shell(t, b, tab: 'Ещё', control: ControlFixture());
    await t.tap(find.byKey(const Key('open-control')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('finding-cash_accumulates|cash|2026-09')));
    await t.pumpAndSettle();
  }),
  Scenario('контроль: качество данных', (t, b) async {
    await _shell(t, b, tab: 'Ещё', control: ControlFixture());
    await t.tap(find.byKey(const Key('open-control')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('control-quality')));
    await t.pumpAndSettle();
  }),
  Scenario('сроки', (t, b) => _shell(t, b, tab: 'Сроки')),
  Scenario(
    'сроки: данные устарели (плашка)',
    (t, b) => _shell(t, b, tab: 'Сроки', stale: true),
  ),
  Scenario('сроки: загрузка (скелетон)', (t, b) async {
    final d = DeadlinesFixture();
    await _shell(t, b, deadlines: d);
    when(d.api.deadlines)
        .thenAnswer((_) => Completer<DeadlinesReport>().future);
    await openTab(t, 'Сроки');
  }),
  Scenario('сроки: ошибка', (t, b) async {
    final d = DeadlinesFixture()..throws(const ApiNetworkError());
    await _shell(t, b, deadlines: d, tab: 'Сроки');
  }),
  for (final id in ['balance', 'profit', 'expenses', 'payments'])
    Scenario('деталь «$id»', (t, b) async {
      await _shell(t, b, tab: 'Графики');
      await openDetail(t, id);
    }),
  for (final (title, path) in [
    ('Деньги на счёте', moneyPath),
    ('Расчёт прогноза', forecastDetailPath),
    ('Движение денег', moneyFlowPath),
  ])
    Scenario(title, (t, b) async {
      await _shell(t, b, tab: 'Ещё', money: MoneyFixture().api);
      GoRouter.of(t.element(find.byType(Scaffold).first)).go(path);
      await t.pumpAndSettle();
      expect(find.text(title), findsWidgets);
    }),
  for (final (title, path) in [
    ('Налоги', taxPath),
    ('Расчёт УСН', taxUsnPath),
    ('Налоговый календарь', taxCalendarPath),
  ])
    Scenario(title, (t, b) async {
      final tf = TaxFixture();
      await _shell(t, b, tab: 'Ещё', tax: tf.api, messages: tf.messages);
      GoRouter.of(t.element(find.byType(Scaffold).first)).go(path);
      await t.pumpAndSettle();
      expect(find.text(title), findsWidgets);
    }),
  for (final (title, path) in [
    ('Магазины', storesPath),
    ('Магазин №1 (ул. Тестовая)', '$storePath?id=$s1Id'),
    ('Сотрудники', employeesPath),
  ])
    Scenario(title, (t, b) async {
      await _shell(
        t,
        b,
        tab: 'Ещё',
        stores: StoresFixture(withMargin: true).api,
      );
      GoRouter.of(t.element(find.byType(Scaffold).first)).go(path);
      await t.pumpAndSettle();
      expect(find.text(title), findsWidgets);
    }),
  Scenario('долги: список', (t, b) async {
    await _shell(t, b, tab: 'Ещё', debts: DebtsFixture());
    await t.tap(find.byKey(const Key('open-debts')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('debts-total')), findsOneWidget);
  }),
  Scenario('долги: лист «Сортировка и фильтры»', (t, b) async {
    await _shell(t, b, tab: 'Ещё', debts: DebtsFixture());
    await t.tap(find.byKey(const Key('open-debts')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('debts-filters')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('debts-filters')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('debts-filters-sheet')), findsOneWidget);
  }),
  Scenario('долги: карточка контрагента', (t, b) async {
    await _shell(t, b, tab: 'Ещё', debts: DebtsFixture());
    await t.tap(find.byKey(const Key('open-debts')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('debt-Покупатель 001')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('debt-Покупатель 001')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('card-amount')), findsOneWidget);
  }),
  Scenario('долги: лист срока оплаты', (t, b) async {
    await _shell(t, b, tab: 'Ещё', debts: DebtsFixture());
    await t.tap(find.byKey(const Key('open-debts')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('debt-Покупатель 001')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('debt-Покупатель 001')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('card-term-change')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('card-term-change')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('term-30')), findsOneWidget);
  }),
  Scenario('ещё', (t, b) => _shell(t, b, tab: 'Ещё')),
  Scenario('ещё: диалог «Выйти из аккаунта?»', (t, b) async {
    await _shell(t, b, tab: 'Ещё');
    await t.tap(find.byKey(const Key('logout')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('logout-dialog')), findsOneWidget);
  }),
  Scenario('настройки', (t, b) async {
    await _shell(t, b, tab: 'Ещё');
    await t.tap(find.byKey(const Key('open-settings')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('settings-title')), findsOneWidget);
  }),
  Scenario('настройки: лист выбора темы', (t, b) async {
    await _shell(t, b, tab: 'Ещё');
    await t.tap(find.byKey(const Key('open-settings')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('setting-theme')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('theme-dark')), findsOneWidget);
  }),
  Scenario('настройки: лист автоблокировки', (t, b) async {
    await _shell(t, b, tab: 'Ещё');
    await t.tap(find.byKey(const Key('open-settings')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('setting-auto-lock')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('auto-lock-immediately')), findsOneWidget);
  }),
  Scenario('настройки: лист согласия на облако', (t, b) async {
    await _shell(t, b, tab: 'Ещё', settingsApi: SettingsFixture());
    await t.tap(find.byKey(const Key('open-settings')));
    await t.pumpAndSettle();
    await _reveal(t, 'setting-cloud');
    await t.tap(find.byKey(const Key('setting-cloud')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('cloud-sheet')), findsOneWidget);
  }),
  Scenario('настройки: лист поддержки', (t, b) async {
    await _shell(t, b, tab: 'Ещё');
    await t.tap(find.byKey(const Key('open-settings')));
    await t.pumpAndSettle();
    await _reveal(t, 'setting-support');
    await t.tap(find.byKey(const Key('setting-support')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('support-sheet')), findsOneWidget);
  }),
  Scenario('настройки: лист напоминаний', (t, b) async {
    await _shell(t, b, tab: 'Ещё');
    await t.tap(find.byKey(const Key('open-settings')));
    await t.pumpAndSettle();
    await _reveal(t, 'setting-reminders');
    await t.tap(find.byKey(const Key('setting-reminders')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('reminders-threeDays')), findsOneWidget);
  }),
  Scenario('настройки: «Ничего не найдено»', (t, b) async {
    await _shell(t, b, tab: 'Ещё');
    await t.tap(find.byKey(const Key('open-settings')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('settings-search')), 'яяя');
    await t.pumpAndSettle();
    expect(find.byKey(const Key('settings-empty')), findsOneWidget);
  }),
];

void main() {
  setUpAll(() {
    registerFallbackValue('');
    loadRoboto();
  });

  group('экран в обеих темах: цвета из палитры, контраст, раскладка и семантика не меняются', () {
    for (final s in scenarios) {
      for (final start in Brightness.values) {
        final other = start == Brightness.light
            ? Brightness.dark
            : Brightness.light;
        testWidgets('${s.name}, старт в теме «${start.name}»', (tester) async {
          final handle = tester.ensureSemantics();
          await s.setup(tester, start);
          auditTheme(tester, start, where: s.name);
          final layout = layoutSnapshot(tester);
          final semantics = semanticsSnapshot(tester);
          if (s.hasText) {
            expect(layout, isNotEmpty, reason: 'на экране есть текст');
          }

          await setSystemBrightness(tester, other);
          auditTheme(tester, other, where: '${s.name} после переключения');
          expect(layoutSnapshot(tester), layout, reason: 'раскладка');
          expect(semanticsSnapshot(tester), semantics, reason: 'семантика');

          await setSystemBrightness(tester, start);
          auditTheme(tester, start, where: '${s.name} после возврата');
          expect(layoutSnapshot(tester), layout, reason: 'раскладка (возврат)');
          expect(
            semanticsSnapshot(tester),
            semantics,
            reason: 'семантика (возврат)',
          );
          handle.dispose();
        });
      }
    }
  });

  group('приложение следует за темой системы', () {
    testWidgets(
      'MaterialApp: светлая и тёмная темы из палитр, режим «как в системе»',
      (tester) async {
        await _app(tester, Brightness.light, AuthFixture(stored: null));
        final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(app.themeMode, ThemeMode.system);
        expect(app.theme!.brightness, Brightness.light);
        expect(app.darkTheme, isNotNull);
        expect(app.darkTheme!.brightness, Brightness.dark);
        expect(app.theme!.scaffoldBackgroundColor, AppPalette.light.background);
        expect(
          app.darkTheme!.scaffoldBackgroundColor,
          AppPalette.dark.background,
        );
      },
    );

    testWidgets(
      'тема переключается вслед за системой, пока приложение открыто',
      (tester) async {
        await _themedApp(tester, Brightness.light);
        Brightness now() =>
            Theme.of(tester.element(find.byType(Scaffold).first)).brightness;
        expect(now(), Brightness.light);
        await setSystemBrightness(tester, Brightness.dark);
        expect(now(), Brightness.dark);
        await setSystemBrightness(tester, Brightness.light);
        expect(now(), Brightness.light);
      },
    );

    for (final b in Brightness.values) {
      testWidgets('системные панели: ${b.name} тема', (tester) async {
        await _app(tester, b, AuthFixture(stored: null));
        final regions = tester
            .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
              find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
            )
            .toList();
        expect(regions, isNotEmpty);
        // внешняя область приложения: значки статус-бара и панель навигации по теме
        final want = systemUiStyleFor(b);
        expect(regions.first.value, want);
        final expectedIcons = b == Brightness.dark
            ? Brightness.light
            : Brightness.dark;
        expect(regions.first.value.statusBarIconBrightness, expectedIcons);
        expect(regions.first.value.statusBarBrightness, b);
      });
    }

    testWidgets('смена темы меняет системные панели вслед за ней', (
      tester,
    ) async {
      await _app(tester, Brightness.light, AuthFixture(stored: null));
      SystemUiOverlayStyle outer() => tester
          .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
            find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
          )
          .first
          .value;
      expect(outer(), systemUiStyleFor(Brightness.light));
      await setSystemBrightness(tester, Brightness.dark);
      expect(outer(), systemUiStyleFor(Brightness.dark));
    });
  });

  group('диалог выхода и плашка в тёмной теме', () {
    testWidgets(
      'диалог: фон карточки тёмной темы, «Выйти» цветом ошибки, «Отмена» акцентом',
      (tester) async {
        await _shell(tester, Brightness.dark, tab: 'Ещё');
        await tester.tap(find.byKey(const Key('logout')));
        await tester.pumpAndSettle();
        final alert = tester.widget<AlertDialog>(find.byType(AlertDialog));
        expect(alert.backgroundColor, AppPalette.dark.card);
        Color colorOf(String key) {
          final button = tester.widget<TextButton>(find.byKey(Key(key)));
          return button.style!.foregroundColor!.resolve({})!;
        }

        expect(colorOf('logout-confirm'), AppPalette.dark.error);
        expect(colorOf('logout-cancel'), AppPalette.dark.accent);
        // подписи те же, что и в светлой теме
        final dialog = find.byKey(const Key('logout-dialog'));
        for (final label in ['Выйти из аккаунта?', 'Отмена', 'Выйти']) {
          expect(
            find.descendant(of: dialog, matching: find.text(label)),
            findsWidgets,
            reason: label,
          );
        }
        await confirmLogoutDialog(tester);
      },
    );

    testWidgets(
      'плашка «Данные могли устареть»: тёмная заливка, жёлтый текст бренда',
      (tester) async {
        await _shell(tester, Brightness.dark, tab: 'Сроки', stale: true);
        final box = tester.widget<Container>(
          find.byKey(const Key('stale-notice')),
        );
        final d = box.decoration! as BoxDecoration;
        expect(d.color, AppPalette.dark.alertBackground);
        expect((d.border! as Border).top.color, AppPalette.dark.alertBorder);
        final samples = [
          for (final sample in textSamples(tester, AppPalette.dark.background))
            if (sample.text.contains('Данные на')) sample,
        ];
        expect(samples, hasLength(1));
        expect(samples.single.color, AppPalette.dark.alertText);
        expect(samples.single.background, AppPalette.dark.alertBackground);
        expect(samples.single.color, AppColors.brandYellow);
      },
    );
  });

  group('индикаторы и кружок вытягивания в обеих темах', () {
    Widget themedApp(Widget home) => MaterialApp(
      theme: buildAppTheme(),
      darkTheme: buildAppTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: home,
    );

    MoneyLoaderPainter loaderPainter(WidgetTester tester) => tester
        .widgetList<CustomPaint>(
          find.descendant(
            of: find.byType(MoneyLoader),
            matching: find.byType(CustomPaint),
          ),
        )
        .map((c) => c.painter)
        .whereType<MoneyLoaderPainter>()
        .single;

    for (final b in Brightness.values) {
      testWidgets(
        'MoneyLoader: цвет акцента темы (${b.name}) и контраст с фоном',
        (tester) async {
          _startIn(tester, b);
          await tester.pumpWidget(
            themedApp(
              const Scaffold(body: Center(child: MoneyLoader.screen())),
            ),
          );
          final p = AppPalette.of(b);
          expect(loaderPainter(tester).color, p.accent);
          expect(
            wcagContrast(loaderPainter(tester).color, p.background),
            greaterThanOrEqualTo(3.0),
          );
        },
      );

      testWidgets(
        'MoneyLoader в неактивной кнопке (${b.name}): виден на её заливке',
        (tester) async {
          _startIn(tester, b);
          await tester.pumpWidget(
            themedApp(
              const Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: null,
                    child: MoneyLoader.inButton(),
                  ),
                ),
              ),
            ),
          );
          final p = AppPalette.of(b);
          expect(loaderPainter(tester).color, p.accent);
          expect(
            wcagContrast(loaderPainter(tester).color, p.disabledButton),
            greaterThanOrEqualTo(3.0),
          );
        },
      );

      testWidgets(
        'кружок вытягивания (${b.name}): заливка карточки, стрелка акцентом',
        (tester) async {
          _startIn(tester, b);
          await tester.pumpWidget(
            themedApp(
              Scaffold(
                body: PullToRefresh(
                  onRefresh: () async {},
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      for (var i = 0; i < 5; i++)
                        SizedBox(height: 80, child: Text('строка $i')),
                    ],
                  ),
                ),
              ),
            ),
          );
          final g = await tester.startGesture(
            tester.getCenter(find.byType(ListView)),
          );
          for (var i = 0; i < 12; i++) {
            await g.moveBy(const Offset(0, 8));
            await tester.pump(const Duration(milliseconds: 16));
          }
          final p = AppPalette.of(b);
          final circle = find.byKey(const Key('pull-refresh-circle'));
          expect(circle, findsOneWidget);
          final material = tester.widget<Material>(
            find.descendant(of: circle, matching: find.byType(Material)).first,
          );
          expect(material.color, p.card);
          final arrow = tester.widget<Icon>(
            find.byKey(const Key('pull-refresh-arrow')).evaluate().isEmpty
                ? find.byType(Icon).first
                : find.descendant(
                    of: find.byKey(const Key('pull-refresh-arrow')),
                    matching: find.byType(Icon),
                  ),
          );
          expect(arrow.color, p.accent);
          expect(wcagContrast(p.accent, p.card), greaterThanOrEqualTo(3.0));
          await g.up();
          await tester.pumpAndSettle();
        },
      );
    }
  });
}
