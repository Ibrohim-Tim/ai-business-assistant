import 'dart:io';

import 'package:app/app/detail_top_bar.dart' show detailBackShortLabel;
import 'package:app/app/router.dart';
import 'package:app/app/shell.dart';
import 'package:app/features/charts/data/charts_models.dart'
    show agingBucketKeys;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/auth_fixture.dart';
import '../support/charts_fixture.dart';
import '../support/control_fixture.dart';
import '../support/debts_fixture.dart';
import '../support/expenses_fixture.dart';
import '../support/money_fixture.dart';
import '../support/overview_fixture.dart';
import '../support/roboto.dart';
import '../support/settings_fixture.dart';
import '../support/stores_fixture.dart' show StoresFixture;
import '../support/tax_fixture.dart';
import 'shell_test.dart' show pumpShell;

// Таблица ВСЕХ точек входа на внутренние экраны: из каждой «назад» ведёт на экран, откуда пришли, подпись кнопки называет его, а нижняя
// панель остаётся на вкладке-источнике. Новая точка входа (`context.go` / `context.push` в `lib/`) обязана получить строку: охрана внизу
// сверяет число вызовов по файлам.

class Entry {
  const Entry(
    this.tab,
    this.steps, {
    required this.labels,
    required this.paths,
  });

  /// Вкладка-источник: подпись панели.
  final String tab;

  /// Ключи, которые нажимаются по очереди; каждое нажатие открывает следующий экран поверх прежнего.
  final List<String> steps;

  /// Подпись кнопки «назад» на каждом открытом экране (название экрана, откуда пришли).
  final List<String> labels;

  /// Путь открытого экрана после каждого шага.
  final List<String> paths;

  @override
  String toString() => '$tab: ${steps.join(' → ')}';
}

const rows = <Entry>[
  // ---- «Ещё»
  Entry('Ещё', ['open-money'], labels: ['Ещё'], paths: ['/more/money']),
  Entry(
    'Ещё',
    ['open-money', 'money-open-flow'],
    labels: ['Ещё', 'Деньги на счёте'],
    paths: ['/more/money', '/more/money/flow'],
  ),
  Entry(
    'Ещё',
    ['open-money', 'money-open-forecast'],
    labels: ['Ещё', 'Деньги на счёте'],
    paths: ['/more/money', '/more/money/forecast'],
  ),
  Entry(
    'Ещё',
    ['open-money', 'money-open-flow', 'flow-open-expenses'],
    labels: ['Ещё', 'Деньги на счёте', 'Движение денег'],
    paths: ['/more/money', '/more/money/flow', '/more/expenses'],
  ),
  Entry(
    'Ещё',
    ['open-money', 'money-open-flow', 'flow-open-control'],
    labels: ['Ещё', 'Деньги на счёте', 'Движение денег'],
    paths: ['/more/money', '/more/money/flow', '/more/control'],
  ),
  Entry('Ещё', ['open-tax'], labels: ['Ещё'], paths: ['/more/tax']),
  Entry(
    'Ещё',
    ['open-tax', 'tax-open-calendar'],
    labels: ['Ещё', 'Налоги'],
    paths: ['/more/tax', '/more/tax/calendar'],
  ),
  Entry(
    'Ещё',
    ['open-tax', 'tax-period-q1'],
    labels: ['Ещё', 'Налоги'],
    paths: ['/more/tax', '/more/tax/usn'],
  ),
  Entry('Ещё', ['open-stores'], labels: ['Ещё'], paths: ['/more/stores']),
  Entry(
    'Ещё',
    ['open-stores', 'store-S1'],
    labels: ['Ещё', 'Магазины'],
    paths: ['/more/stores', '/more/stores/store'],
  ),
  Entry(
    'Ещё',
    ['open-employees'],
    labels: ['Ещё'],
    paths: ['/more/stores/employees'],
  ),
  Entry('Ещё', ['open-debts'], labels: ['Ещё'], paths: ['/more/debts']),
  Entry(
    'Ещё',
    ['open-debts', 'debts-assumed'],
    labels: ['Ещё', 'Долги'],
    paths: ['/more/debts', '/more/settings'],
  ),
  Entry('Ещё', ['open-expenses'], labels: ['Ещё'], paths: ['/more/expenses']),
  Entry(
    'Ещё',
    ['open-expenses', 'expenses-plaque'],
    labels: ['Ещё', 'Расходы'],
    paths: ['/more/expenses', '/more/expenses/review'],
  ),
  Entry('Ещё', ['open-control'], labels: ['Ещё'], paths: ['/more/control']),
  Entry(
    'Ещё',
    ['open-control', 'control-quality'],
    labels: ['Ещё', 'Контроль учёта'],
    paths: ['/more/control', '/more/control/quality'],
  ),
  Entry('Ещё', ['open-settings'], labels: ['Ещё'], paths: ['/more/settings']),
  // ---- «Обзор»
  Entry(
    'Обзор',
    ['control-summary-card'],
    labels: ['Обзор'],
    paths: ['/more/control'],
  ),
  Entry(
    'Обзор',
    ['control-summary-card', 'control-quality'],
    labels: ['Обзор', 'Контроль учёта'],
    paths: ['/more/control', '/more/control/quality'],
  ),
  // ---- «Графики»
  Entry(
    'Графики',
    ['detail-open-balance'],
    labels: ['Графики'],
    paths: ['/charts/balance'],
  ),
  Entry(
    'Графики',
    ['detail-open-profit'],
    labels: ['Графики'],
    paths: ['/charts/profit'],
  ),
  Entry(
    'Графики',
    ['detail-open-expenses'],
    labels: ['Графики'],
    paths: ['/charts/expenses'],
  ),
  Entry(
    'Графики',
    ['detail-open-receivables'],
    labels: ['Графики'],
    paths: ['/charts/receivables'],
  ),
  Entry(
    'Графики',
    ['detail-open-payments'],
    labels: ['Графики'],
    paths: ['/charts/payments'],
  ),
];

/// Переходы «Обзора» и «Графиков» по карточкам, плиткам и ссылкам «все»: открываются тем же `context.go` по путям из `highlightPath`,
/// `insightDetailPath` и `chart_details`; «назад» (по одному экрану) доходит до корня вкладки.
final tabTargets = <(String, String)>[
  for (final path in [
    homeBalancePath,
    homeExpensesPath,
    homeReceivablesPath,
    homePaymentsPath,
    homeProfitPath,
    homeExpensesAllPath,
    debtsUri('/home/debts', 'suppliers'),
    homeDebtorsPath(agingBucketKeys.first),
  ])
    ('/home', path),
  for (final path in [
    chartsExpensesAllPath,
    chartsDebtorsPath(agingBucketKeys.first),
  ])
    ('/charts', path),
];

Future<GoRouter> pumpApp(WidgetTester t) async {
  final tax = TaxFixture();
  await pumpShell(
    t,
    authFixture: AuthFixture(hasTaxProfile: true),
    overview: OverviewFixture(),
    charts: ChartsFixture(),
    control: ControlFixture()..summaryReturns(2),
    debts: DebtsFixture(),
    expenses: ExpensesFixture(),
    money: MoneyFixture().api,
    tax: tax.api,
    messages: tax.messages,
    stores: StoresFixture().api,
    settingsFixture: SettingsFixture(),
  );
  return GoRouter.of(t.element(find.byType(AppNavBar)));
}

Future<void> openTab(WidgetTester t, String tab) async {
  await t.tap(find.byKey(Key('nav-$tab')));
  await t.pumpAndSettle();
}

Future<void> tapKey(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  for (var i = 0; i < 40 && f.evaluate().isEmpty; i++) {
    await t.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await t.pump();
  }
  expect(f, findsWidgets, reason: 'нет «$key»');
  await t.ensureVisible(f.first);
  await t.pumpAndSettle();
  await t.tap(f.first);
  await t.pumpAndSettle();
}

/// Кнопка «назад» открытого экрана: у «Настроек» свой ключ.
Finder backButton() {
  final settings = find.byKey(const Key('settings-back'));
  return settings.evaluate().isNotEmpty
      ? settings
      : find.byKey(const Key('detail-back'));
}

String backLabel(WidgetTester t) => t
    .widget<Text>(
      find.descendant(of: backButton(), matching: find.byType(Text)).first,
    )
    .data!;

String tabRoot(String tab) => switch (tab) {
  'Обзор' => '/home',
  'Графики' => '/charts',
  'Ещё' => '/more',
  _ => throw ArgumentError(tab),
};

void main() {
  setUpAll(loadRoboto);

  for (final e in rows) {
    testWidgets('$e: экраны, подписи «назад» и возврат в исходный экран', (
      t,
    ) async {
      final router = await pumpApp(t);
      if (e.tab != 'Обзор') await openTab(t, e.tab);
      final root = tabRoot(e.tab);
      expect(router.state.uri.path, root);
      for (var i = 0; i < e.steps.length; i++) {
        await tapKey(t, e.steps[i]);
        expect(
          router.state.uri.path,
          e.paths[i],
          reason: 'после шага ${e.steps[i]}',
        );
        // длинное название не влезает в четверть ширины панели, тогда кнопка называется «Назад» (правило проверяет detail_top_bar_test)
        expect(
          backLabel(t),
          anyOf(e.labels[i], detailBackShortLabel),
          reason: 'подпись «назад» на ${e.paths[i]}',
        );
        expect(
          find.byType(AppNavBar),
          findsNothing,
          reason: 'на подробностях панели нет',
        );
      }
      for (var i = e.steps.length - 1; i >= 0; i--) {
        await t.tap(backButton());
        await t.pumpAndSettle();
        final expected = i == 0 ? root : e.paths[i - 1];
        expect(
          router.state.uri.path,
          expected,
          reason: '«назад» с ${e.paths[i]}',
        );
      }
      expect(
        find.byType(AppNavBar),
        findsOneWidget,
        reason: 'панель вернулась',
      );
      final nav = t.widget<AppNavBar>(find.byType(AppNavBar));
      expect(
        nav.currentIndex,
        tabPaths.indexOf(root),
        reason: 'выбрана вкладка-источник',
      );
    });
  }

  for (final (root, path) in tabTargets) {
    testWidgets(
      '${root == '/home' ? 'Обзор' : 'Графики'} → $path: «назад» до корня вкладки',
      (t) async {
        final router = await pumpApp(t);
        if (root == '/charts') await openTab(t, 'Графики');
        router.go(path);
        await t.pumpAndSettle();
        expect(router.state.uri.path, Uri.parse(path).path);
        for (var i = 0; i < 4 && router.state.uri.path != root; i++) {
          expect(backLabel(t), isNotEmpty);
          await t.tap(backButton());
          await t.pumpAndSettle();
          expect(router.state.uri.path, anyOf(root, startsWith('$root/')));
        }
        expect(router.state.uri.path, root);
        expect(find.byType(AppNavBar), findsOneWidget);
      },
    );
  }

  test('охрана: каждый переход `context.go` и `context.push` в lib/ учтён в таблице', () {
    // число вызовов по файлам на момент составления таблицы; новая точка входа меняет число и роняет тест: добавьте строку в `rows`
    // (или в `tabTargets`) и обновите число здесь
    const known = <String, int>{
      'lib/app/router.dart': 1,
      'lib/app/ui/detail_page.dart': 1,
      'lib/features/charts/ui/chart_details.dart': 1,
      'lib/features/charts/ui/charts_screen.dart': 5,
      'lib/features/control/ui/control_screen.dart': 2,
      'lib/features/debts/ui/debts_screen.dart': 3,
      'lib/features/expenses/ui/expenses_screen.dart': 4,
      'lib/features/more/ui/more_screen.dart': 9,
      'lib/features/money/ui/money_flow_screen.dart': 2,
      'lib/features/money/ui/money_screen.dart': 3,
      'lib/features/overview/ui/overview_screen.dart': 2,
      'lib/features/settings/ui/settings_screen.dart': 1,
      'lib/features/stores/ui/stores_screens.dart': 1,
      'lib/features/tax/ui/tax_screens.dart': 2,
    };
    final call = RegExp(r'context\s*\.\s*(go|push)\(');
    final found = <String, int>{};
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final n = call.allMatches(f.readAsStringSync()).length;
      if (n > 0) found[f.path] = n;
    }
    expect(
      found,
      known,
      reason: 'число переходов по файлам изменилось: новая точка входа должна получить строку в таблице back_navigation_test.dart',
    );
  });
}
