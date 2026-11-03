import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../features/auth/bloc/auth_cubit.dart';
import 'router.dart';

/// Корень приложения: маршруты по состоянию сессии и повторная блокировка при возврате из фона.
class AssistantApp extends StatefulWidget {
  const AssistantApp({super.key, required this.auth});

  final AuthCubit auth;

  @override
  State<AssistantApp> createState() => _AssistantAppState();
}

class _AssistantAppState extends State<AssistantApp>
    with WidgetsBindingObserver {
  late final GoRouter _router = buildRouter(widget.auth);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
        widget.auth.onAppPaused();
      case AppLifecycleState.resumed:
        widget.auth.onAppResumed();
      default:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider<AuthCubit>.value(
      value: widget.auth,
      child: MaterialApp.router(
        title: 'Ассистент',
        theme: ThemeData(colorSchemeSeed: Colors.indigo),
        routerConfig: _router,
      ),
    );
  }
}
