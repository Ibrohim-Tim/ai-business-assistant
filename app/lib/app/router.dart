import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';

import '../core/device/device_label.dart';
import '../features/auth/bloc/auth_cubit.dart';
import '../features/auth/bloc/auth_state.dart';
import '../features/auth/ui/code_screen.dart';
import '../features/auth/ui/lock_screen.dart';
import '../features/auth/ui/retry_screen.dart';
import '../features/auth/ui/splash_screen.dart';
import '../features/home/ui/home_screen.dart';

/// Единственный допустимый маршрут для состояния сессии.
String pathFor(AuthState state) => switch (state) {
  AuthStarting() || AuthConnecting() => '/start',
  AuthNeedsCode() => '/code',
  AuthLocked() => '/lock',
  AuthUnavailable() => '/unavailable',
  AuthAuthenticated() => '/home',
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
  Future<String> Function() readLabel = readDeviceLabel,
}) {
  final refresh = AuthRefresh(auth.stream);
  return GoRouter(
    initialLocation: pathFor(auth.state),
    refreshListenable: refresh,
    redirect: (context, state) {
      final allowed = pathFor(auth.state);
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
      GoRoute(path: '/home', builder: (_, _) => const HomeScreen()),
    ],
  );
}
