import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/shell.dart';

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/control_fixture.dart';
import '../support/debts_fixture.dart';
import '../support/expenses_fixture.dart';
import '../support/money_fixture.dart';
import '../support/roboto.dart';
import '../support/settings_fixture.dart';
import '../support/stores_fixture.dart';
import '../support/tax_fixture.dart';
import 'shell_test.dart' show pumpShell;

// Охрана общих переходов (этап Б2): каждый маршрут роутера либо строит страницу сам (`pageBuilder:`: общий сдвиг iOS из темы или
// затухание `fadePage`), либо назван ниже исключением с причиной. Маршрут с `builder:` внутри ветки вкладки получал страницу без
// перехода (длительность 0): так «Деньги», «Налоги» и «Магазины» открывались рывком. Второй тест открывает каждый внутренний экран и
// проверяет, что страница идёт сдвигом `detailPushDuration` / `detailPopDuration`. Новый маршрут без общего перехода роняет первый
// тест, новый внутренний маршрут без строки в таблице — второй.

/// Маршрут с `builder:` допустим только здесь. Путь полный, причина обязательна.
const Map<String, String> builderRouteExceptions = {
  '/start': 'заставка: первый экран, перехода «откуда» нет, дальше его уводит fadePage следующего маршрута',
  '/home': 'корень вкладки: смену вкладок рисует TabCrossFade (tabSwitchFade)',
  '/charts': 'корень вкладки: TabCrossFade',
  '/ai': 'корень вкладки: TabCrossFade',
  '/deadlines': 'корень вкладки: TabCrossFade',
  '/more': 'корень вкладки: TabCrossFade',
};

/// Внутренние экраны: путь, с какой вкладки открывается. Таблица «маршрут → переход» (все — страница с общим сдвигом из темы).
const List<(String path, String tab)> detailTable = [
  ('/more/settings', '/more'),
  ('/more/settings/pin', '/more'),
  ('/more/money', '/more'),
  ('/more/money/forecast', '/more'),
  ('/more/money/flow', '/more'),
  ('/more/tax', '/more'),
  ('/more/tax/usn', '/more'),
  ('/more/tax/calendar', '/more'),
  ('/more/stores', '/more'),
  ('/more/stores/store?id=s1', '/more'),
  ('/more/stores/employees', '/more'),
  ('/more/expenses', '/more'),
  ('/more/expenses/category?name=Аренда', '/more'),
  ('/more/expenses/review', '/more'),
  ('/more/control', '/more'),
  ('/more/control/finding?key=k', '/more'),
  ('/more/control/quality', '/more'),
  ('/more/debts', '/more'),
  ('/more/debts/card?side=customers&name=A', '/more'),
  ('/charts/balance', '/charts'),
  ('/charts/expenses', '/charts'),
  ('/charts/expenses/all', '/charts'),
  ('/charts/expenses/all/category?name=Аренда', '/charts'),
  ('/charts/expenses/all/review', '/charts'),
  ('/charts/payments', '/charts'),
  ('/charts/profit', '/charts'),
  ('/charts/receivables', '/charts'),
  ('/charts/receivables/overdue_1_30', '/charts'),
  ('/charts/debts', '/charts'),
  ('/charts/debts/card?side=customers&name=A', '/charts'),
  ('/home/balance', '/home'),
  ('/home/expenses', '/home'),
  ('/home/expenses/all', '/home'),
  ('/home/expenses/all/category?name=Аренда', '/home'),
  ('/home/expenses/all/review', '/home'),
  ('/home/payments', '/home'),
  ('/home/profit', '/home'),
  ('/home/receivables', '/home'),
  ('/home/receivables/overdue_1_30', '/home'),
  ('/home/debts', '/home'),
  ('/home/debts/card?side=customers&name=A', '/home'),
];

/// Полные пути всех маршрутов с их признаком «страницу строит pageBuilder».
void _walk(
  List<RouteBase> routes,
  String parent,
  List<({String path, bool pageBuilder})> out,
) {
  for (final r in routes) {
    var path = parent;
    if (r is GoRoute) {
      path = r.path.startsWith('/')
          ? r.path
          : (parent == '/' ? '/${r.path}' : '$parent/${r.path}');
      out.add((path: path, pageBuilder: r.pageBuilder != null));
    }
    _walk(r.routes, path, out);
  }
}

RegExp _pattern(String routePath) => RegExp(
  '^${routePath.replaceAllMapped(RegExp(r':[A-Za-z]+'), (_) => '[^/?]+')}\$',
);

void main() {
  setUpAll(loadRoboto);

  Future<GoRouter> pump(WidgetTester t) async {
    await pumpShell(
      t,
      money: MoneyFixture().api,
      tax: TaxFixture().api,
      stores: StoresFixture().api,
      expenses: ExpensesFixture(),
      control: ControlFixture(),
      debts: DebtsFixture(),
      settingsFixture: SettingsFixture(),
    );
    return GoRouter.of(t.element(find.byType(AppShell)));
  }

  testWidgets('каждый маршрут строит страницу сам или назван исключением', (
    t,
  ) async {
    final router = await pump(t);
    final all = <({String path, bool pageBuilder})>[];
    _walk(router.configuration.routes, '', all);
    expect(all.length, greaterThan(40), reason: 'обход нашёл маршруты роутера');
    final plain = [
      for (final r in all)
        if (!r.pageBuilder) r.path,
    ];
    for (final path in plain) {
      expect(
        builderRouteExceptions.containsKey(path),
        isTrue,
        reason:
            'маршрут $path строится через builder: страница без перехода. Используйте pageBuilder (`_materialPage`, `_detailPage`, `fadePage`) или назовите исключение с причиной',
      );
    }
    for (final path in builderRouteExceptions.keys) {
      expect(
        plain,
        contains(path),
        reason: 'исключение $path больше не нужно: у маршрута есть pageBuilder',
      );
    }
  });

  testWidgets('каждый внутренний маршрут есть в таблице переходов', (t) async {
    final router = await pump(t);
    final all = <({String path, bool pageBuilder})>[];
    _walk(router.configuration.routes, '', all);
    final tablePaths = [for (final r in detailTable) r.$1.split('?').first];
    for (final route in all) {
      if (builderRouteExceptions.containsKey(route.path)) continue;
      if (!route.path.startsWith('/more/') &&
          !route.path.startsWith('/charts/') &&
          !route.path.startsWith('/home/')) {
        continue; // экраны вне оболочки (код, вход, «Оплата истекла»): их страницы проверяет первый тест
      }
      final re = _pattern(route.path);
      expect(
        tablePaths.any(re.hasMatch),
        isTrue,
        reason:
            'у внутреннего маршрута ${route.path} нет строки в таблице detailTable: добавьте её (путь и вкладка-источник)',
      );
    }
  });

  test('экраны вне оболочки («Оплата истекла», «Нет связи») открываются общим затуханием statusScreenFade', () {
    final source = File('lib/app/router.dart').readAsStringSync();
    for (final path in ['/expired', '/unavailable']) {
      final start = source.indexOf("path: '$path'");
      expect(start, greaterThan(0), reason: path);
      final block = source.substring(start, source.indexOf('GoRoute(', start));
      expect(block, contains('pageBuilder'), reason: path);
      expect(block, contains('fadePage('), reason: path);
      expect(
        block,
        contains('motionDuration(context, statusScreenFade)'),
        reason: '$path: длительность с учётом «Уменьшить движение»',
      );
    }
  });

  for (final (path, tab) in detailTable) {
    testWidgets('переход: $path', (t) async {
      final router = await pump(t);
      if (tab != '/home') {
        router.go(tab);
        await t.pumpAndSettle();
      }
      router.push(path);
      await t.pump();
      await t.pump(const Duration(milliseconds: 60));
      final route = ModalRoute.of(t.element(find.byType(Scaffold).last))!;
      expect(
        route.animation!.status,
        AnimationStatus.forward,
        reason: '$path открывается анимацией, а не рывком',
      );
      expect(route.transitionDuration, detailPushDuration);
      expect(route.reverseTransitionDuration, detailPopDuration);
    });
  }
}
