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

/// Детали вкладки «Графики» (макеты 2–5): внутри ветки «Графики», без панели вкладок, с кнопкой «назад». Перехода из карточек
/// «Доходы и расходы» и «Прибыль» в макете нет, деталей у них нет. Допустимы только эти пути (не префикс `/charts/…`).
const String chartsPathRoot = '/charts';
const String chartsBalancePath = '/charts/balance';
const String chartsExpensesPath = '/charts/expenses';
const String chartsReceivablesPath = '/charts/receivables';
const String chartsPaymentsPath = '/charts/payments';
const List<String> chartDetailPaths = [
  chartsBalancePath,
  chartsExpensesPath,
  chartsReceivablesPath,
  chartsPaymentsPath,
];

/// Путь допустим вошедшему: вкладка или деталь графиков.
bool isSignedInPath(String path) =>
    tabPaths.contains(path) || chartDetailPaths.contains(path);

/// Деталь графиков: панель вкладок на ней скрыта.
bool isChartDetailPath(String path) => chartDetailPaths.contains(path);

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
Page<void> _detailPage(GoRouterState state, Widget child) =>
    MaterialPage<void>(key: state.pageKey, child: child);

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
      // Оболочка вкладок: у каждой ветки свой навигатор, состояние вкладки сохраняется при переключении. Cubit каждой
      // вкладки живёт ровно столько, сколько ветка: при блокировке или выходе роутер уводит из оболочки, Cubit закрывается и
      // данные пропадают, после разблокировки загружаются заново. Ветка строится при первом открытии вкладки: «Сроки»
      // грузятся, когда их впервые открыли.
      StatefulShellRoute.indexedStack(
        builder: (_, state, shell) => AppShell(
          navigationShell: shell,
          showNavBar: !isChartDetailPath(state.uri.path),
        ),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/home',
                builder: (_, _) => BlocProvider(
                  create: (_) => OverviewCubit(api: overviewApi)..load(),
                  child: const OverviewScreen(),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              // Графики: пять Cubit (по одному на запрос, «Доходы и расходы» с «Прибылью» делят ряд), создаются и грузятся,
              // когда вкладку впервые открыли; ошибка одной карточки не трогает остальные. Провайдеры стоят над и вкладкой,
              // и её деталями (`ShellRoute` внутри ветки): деталь читает те же Cubit, и открытие детали новых запросов не
              // даёт. Cubit прошлого месяца расходов создаётся лениво, когда месяц выбрали в детали.
              ShellRoute(
                builder: (_, _, child) => MultiBlocProvider(
                  providers: [
                    BlocProvider(
                      create: (_) => ChartCubit<BalanceChart>(
                        loader: (m) => chartsApi.balance(months: m),
                      )..load(),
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
                      create: (_) => ChartCubit<AgingChart>(
                        loader: (_) => chartsApi.receivablesAging(),
                      )..load(),
                    ),
                    BlocProvider(
                      create: (_) => ChartCubit<PaymentsChart>(
                        loader: (_) => chartsApi.payments30d(),
                      )..load(),
                    ),
                    BlocProvider(
                      create: (_) => ExpensesLastMonthCubit(
                        loader: (_) => chartsApi.expensesLastMonth(),
                      )..load(),
                    ),
                  ],
                  child: child,
                ),
                routes: [
                  GoRoute(
                    path: '/charts',
                    builder: (_, _) => const ChartsScreen(),
                    routes: [
                      GoRoute(
                        path: 'balance',
                        pageBuilder: (_, state) =>
                            _detailPage(state, const BalanceDetailScreen()),
                      ),
                      GoRoute(
                        path: 'expenses',
                        pageBuilder: (_, state) =>
                            _detailPage(state, const ExpensesDetailScreen()),
                      ),
                      GoRoute(
                        path: 'receivables',
                        pageBuilder: (_, state) =>
                            _detailPage(state, const ReceivablesDetailScreen()),
                      ),
                      GoRoute(
                        path: 'payments',
                        pageBuilder: (_, state) =>
                            _detailPage(state, const PaymentsDetailScreen()),
                      ),
                    ],
                  ),
                ],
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
