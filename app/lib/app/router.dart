import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show MaterialPage, Page, Widget;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../core/device/device_label.dart';
import '../features/auth/bloc/auth_cubit.dart';
import '../features/auth/bloc/auth_state.dart';
import '../features/auth/ui/code_screen.dart';
import '../features/auth/ui/lock_screen.dart';
import '../features/auth/ui/retry_screen.dart';
import '../features/auth/ui/splash_screen.dart';
import '../features/charts/bloc/chart_cubit.dart';
import '../features/charts/data/charts_api.dart';
import '../features/charts/data/charts_models.dart';
import '../features/charts/ui/chart_details.dart';
import '../features/charts/ui/debtors_screen.dart';
import '../features/charts/ui/charts_screen.dart';
import '../features/deadlines/bloc/deadlines_cubit.dart';
import '../features/deadlines/data/deadlines_api.dart';
import '../features/deadlines/ui/deadlines_screen.dart';
import '../features/more/ui/more_screen.dart';
import '../features/subscription/ui/expired_screen.dart';
import '../features/overview/bloc/overview_cubit.dart';
import '../features/overview/data/overview_api.dart';
import '../features/overview/ui/overview_screen.dart';
import 'shell.dart';

/// Вкладки основного экрана, в порядке [appDestinations]: «Обзор» (`/home`, он же маршрут по умолчанию после входа),
/// «Графики», «Сроки», «Ещё». Новая вкладка — новая ветка в [buildRouter], новый путь здесь и новая запись в
/// [appDestinations] на том же месте (тест сверяет длины и порядок).
const List<String> tabPaths = ['/home', '/charts', '/deadlines', '/more'];

/// Подробности (макеты 2–5 и «Прибыль»): экраны без панели вкладок, с кнопкой «назад». Один и тот же набор экранов лежит в двух
/// ветках: под вкладкой «Графики» (`/charts/…`, «назад» на «Графики») и под вкладкой «Обзор» (`/home/…`, «назад» на «Обзор»,
/// положение прокрутки «Обзора» сохраняется). Перехода из карточки «Доходы и расходы» нет. Допустимы только перечисленные пути
/// (не префикс).
const String chartsPathRoot = '/charts';
const String chartsBalancePath = '/charts/balance';
const String chartsExpensesPath = '/charts/expenses';
const String chartsReceivablesPath = '/charts/receivables';
const String chartsPaymentsPath = '/charts/payments';
const String chartsProfitPath = '/charts/profit';
const List<String> chartDetailPaths = [
  chartsBalancePath,
  chartsExpensesPath,
  chartsReceivablesPath,
  chartsPaymentsPath,
  chartsProfitPath,
];

const String homePathRoot = '/home';
const String homeBalancePath = '/home/balance';
const String homeExpensesPath = '/home/expenses';
const String homeReceivablesPath = '/home/receivables';
const String homePaymentsPath = '/home/payments';
const String homeProfitPath = '/home/profit';
const List<String> homeDetailPaths = [
  homeBalancePath,
  homeExpensesPath,
  homeReceivablesPath,
  homePaymentsPath,
  homeProfitPath,
];

/// Список должников одной корзины «Кто должен» лежит на уровень глубже подробностей дебиторки: `/charts/receivables/<корзина>` и
/// `/home/receivables/<корзина>`. Допустимы только шесть известных корзин (`agingBucketKeys`), любой другой хвост уводит на «Обзор».
String chartsDebtorsPath(String bucket) => '$chartsReceivablesPath/$bucket';
String homeDebtorsPath(String bucket) => '$homeReceivablesPath/$bucket';
final List<String> chartsDebtorsPaths = [
  for (final k in agingBucketKeys) chartsDebtorsPath(k),
];
final List<String> homeDebtorsPaths = [
  for (final k in agingBucketKeys) homeDebtorsPath(k),
];

/// Путь допустим вошедшему: вкладка или подробности (из «Графиков» или из «Обзора»), в том числе список должников корзины.
bool isSignedInPath(String path) =>
    tabPaths.contains(path) || isDetailPath(path);

/// Подробности: панель вкладок на них скрыта.
bool isDetailPath(String path) =>
    chartDetailPaths.contains(path) ||
    homeDetailPaths.contains(path) ||
    chartsDebtorsPaths.contains(path) ||
    homeDebtorsPaths.contains(path);

/// Откуда открыты подробности: от этого зависят подпись кнопки «назад» и запасной переход, когда под экраном нет вкладки.
enum DetailOrigin { charts, overview }

/// Происхождение по префиксу пути: `/home/…` — «Обзор», всё остальное — «Графики».
DetailOrigin detailOriginOf(String path) => path.startsWith('$homePathRoot/')
    ? DetailOrigin.overview
    : DetailOrigin.charts;

/// Единственный допустимый маршрут для состояния сессии (при неактивной подписке — экран «Оплата истекла»). Для вошедшего это начальный маршрут; любая вкладка из [tabPaths]
/// тоже допустима (см. `redirect`).
String pathFor(AuthState state) => switch (state) {
  AuthStarting() || AuthConnecting() => '/start',
  AuthNeedsCode() => '/code',
  AuthLocked() => '/lock',
  AuthUnavailable() => '/unavailable',
  AuthAuthenticated() => '/home',
  AuthSubscriptionInactive() => '/expired',
};

/// Уведомляет go_router о смене состояния сессии.
class AuthRefresh extends ChangeNotifier {
  AuthRefresh(Stream<AuthState> states) {
    _subscription = states.listen((_) => notifyListeners());
  }

  late final StreamSubscription<AuthState> _subscription;

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }
}

/// Страница детали: обычный переход со сдвигом и жестом «назад» от левого края на iOS. Без своего `MaterialPage` go_router внутри
/// вложенной ветки собирает страницы без перехода и без жеста (проверено тестом).
Page<void> _detailPage(GoRouterState state, Widget child) => MaterialPage<void>(
  key: state.pageKey,
  child: DetailOriginScope(
    origin: detailOriginOf(state.uri.path),
    child: child,
  ),
);

/// Страница списка должников корзины: свой Cubit на каждое открытие (один запрос), закрывается вместе со страницей.
Page<void> _debtorsPage(GoRouterState state, ChartsApi chartsApi) {
  final bucket = state.pathParameters['bucket'] ?? '';
  return _detailPage(
    state,
    BlocProvider(
      create: (_) => ChartCubit<DebtorsChart>(
        loader: (_) => chartsApi.receivablesDebtors(bucket),
      )..load(),
      child: DebtorsScreen(bucket: bucket),
    ),
  );
}

/// Дочерние маршруты подробностей: одни и те же пять экранов под `/charts` и под `/home`; у дебиторки ещё список должников корзины.
List<GoRoute> _detailRoutes(ChartsApi chartsApi) => [
  GoRoute(
    path: 'balance',
    pageBuilder: (_, state) => _detailPage(state, const BalanceDetailScreen()),
  ),
  GoRoute(
    path: 'expenses',
    pageBuilder: (_, state) => _detailPage(state, const ExpensesDetailScreen()),
  ),
  GoRoute(
    path: 'receivables',
    pageBuilder: (_, state) =>
        _detailPage(state, const ReceivablesDetailScreen()),
    routes: [
      GoRoute(
        path: ':bucket',
        pageBuilder: (_, state) => _debtorsPage(state, chartsApi),
      ),
    ],
  ),
  GoRoute(
    path: 'payments',
    pageBuilder: (_, state) => _detailPage(state, const PaymentsDetailScreen()),
  ),
  GoRoute(
    path: 'profit',
    pageBuilder: (_, state) => _detailPage(state, const ProfitDetailScreen()),
  ),
];

/// Cubit данных «Графиков» и подробностей: пять рядов (по одному на запрос, «Доходы и расходы» с «Прибылью» делят `cashflow`) и
/// «прошлый месяц» расходов. Стоят над оболочкой, поэтому «Обзор» и «Графики» читают одни и те же. Создаются лениво: Cubit
/// появляется и грузится, когда его первый раз прочитал экран (вкладка «Графики» читает все пять, подробности из «Обзора» — только
/// свой). Закрываются вместе с оболочкой: блокировка, выход и «Оплата истекла» уводят из неё, данные пропадают.
Widget _withChartCubits(ChartsApi chartsApi, Widget child) => MultiBlocProvider(
  providers: [
    BlocProvider(
      create: (_) =>
          ChartCubit<BalanceChart>(loader: (m) => chartsApi.balance(months: m))
            ..load(),
    ),
    BlocProvider(
      create: (_) => ChartCubit<CashflowChart>(
        loader: (m) => chartsApi.cashflow(months: m),
      )..load(),
    ),
    BlocProvider(
      create: (_) => ChartCubit<ExpensesChart>(
        loader: (_) => chartsApi.expensesByCategory(),
      )..load(),
    ),
    BlocProvider(
      create: (_) =>
          ChartCubit<AgingChart>(loader: (_) => chartsApi.receivablesAging())
            ..load(),
    ),
    BlocProvider(
      create: (_) =>
          ChartCubit<PaymentsChart>(loader: (_) => chartsApi.payments30d())
            ..load(),
    ),
    BlocProvider(
      create: (_) =>
          ExpensesLastMonthCubit(loader: (_) => chartsApi.expensesLastMonth())
            ..load(),
    ),
  ],
  child: child,
);

/// Маршруты зависят только от состояния сессии: любой другой путь перенаправляется на допустимый.
GoRouter buildRouter(
  AuthCubit auth, {
  required OverviewApi overviewApi,
  required DeadlinesApi deadlinesApi,
  required ChartsApi chartsApi,
  Future<String> Function() readLabel = readDeviceLabel,
}) {
  final refresh = AuthRefresh(auth.stream);
  return GoRouter(
    initialLocation: pathFor(auth.state),
    refreshListenable: refresh,
    redirect: (context, state) {
      final allowed = pathFor(auth.state);
      // Вошедший может быть на любой вкладке; остальным допустим ровно один маршрут.
      if (auth.state is AuthAuthenticated) {
        return isSignedInPath(state.matchedLocation) ? null : allowed;
      }
      return state.matchedLocation == allowed ? null : allowed;
    },
    routes: [
      GoRoute(path: '/start', builder: (_, _) => const SplashScreen()),
      GoRoute(
        path: '/code',
        builder: (_, _) => CodeScreen(readLabel: readLabel),
      ),
      GoRoute(path: '/lock', builder: (_, _) => const LockScreen()),
      GoRoute(path: '/unavailable', builder: (_, _) => const RetryScreen()),
      // «Оплата истекла» вне оболочки вкладок: без нижней панели, а Cubit вкладок закрываются вместе с оболочкой.
      GoRoute(path: '/expired', builder: (_, _) => const ExpiredScreen()),
      // Оболочка вкладок: у каждой ветки свой навигатор, состояние вкладки сохраняется при переключении. Cubit «Обзора» и
      // «Сроков» живут ровно столько, сколько их ветка; Cubit графиков стоят над оболочкой (см. [_withChartCubits]). При
      // блокировке или выходе роутер уводит из оболочки, все Cubit закрываются и данные пропадают, после разблокировки
      // загружаются заново. Ветка строится при первом открытии вкладки: «Сроки» грузятся, когда их впервые открыли.
      StatefulShellRoute.indexedStack(
        builder: (_, state, shell) => _withChartCubits(
          chartsApi,
          AppShell(
            navigationShell: shell,
            showNavBar: !isDetailPath(state.uri.path),
          ),
        ),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: homePathRoot,
                builder: (_, _) => BlocProvider(
                  create: (_) => OverviewCubit(api: overviewApi)..load(),
                  child: const OverviewScreen(),
                ),
                routes: _detailRoutes(chartsApi),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: chartsPathRoot,
                builder: (_, _) => const ChartsScreen(),
                routes: _detailRoutes(chartsApi),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/deadlines',
                builder: (_, _) => BlocProvider(
                  create: (_) => DeadlinesCubit(api: deadlinesApi)..load(),
                  child: const DeadlinesScreen(),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(path: '/more', builder: (_, _) => const MoreScreen()),
            ],
          ),
        ],
      ),
    ],
  );
}
