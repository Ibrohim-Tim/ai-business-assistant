import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../core/device/device_label.dart';
import '../features/auth/bloc/auth_cubit.dart';
import '../features/overview/data/overview_api.dart';
import 'router.dart';

/// Корень приложения: маршруты по состоянию сессии и повторная блокировка при возврате из фона.
class AssistantApp extends StatefulWidget {
  const AssistantApp({
    super.key,
    required this.auth,
    required this.overview,
    this.readLabel = readDeviceLabel,
  });

  final AuthCubit auth;

  /// Запросы «Обзора»; Cubit создаётся на маршруте `/home`.
  final OverviewApi overview;

  /// Название устройства для активации; подменяется в тестах.
  final Future<String> Function() readLabel;

  @override
  State<AssistantApp> createState() => _AssistantAppState();
}

class _AssistantAppState extends State<AssistantApp>
    with WidgetsBindingObserver {
  late final GoRouter _router = buildRouter(
    widget.auth,
    overviewApi: widget.overview,
    readLabel: widget.readLabel,
  );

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
