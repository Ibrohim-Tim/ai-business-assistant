import 'dart:async';

import 'package:flutter/foundation.dart';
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
        return tabPaths.contains(state.matchedLocation) ? null : allowed;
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
        builder: (_, _, shell) => AppShell(navigationShell: shell),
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
              // когда вкладку впервые открыли; ошибка одной карточки не трогает остальные.
              GoRoute(
                path: '/charts',
                builder: (_, _) => MultiBlocProvider(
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
                  ],
                  child: const ChartsScreen(),
                ),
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
