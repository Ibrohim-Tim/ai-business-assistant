import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../core/device/device_label.dart';
import '../core/time/app_clock.dart';
import '../features/auth/bloc/auth_cubit.dart';
import '../features/charts/data/charts_api.dart';
import '../features/deadlines/data/deadlines_api.dart';
import '../features/overview/data/overview_api.dart';
import 'privacy_cover_channel.dart';
import 'router.dart';
import 'theme.dart';

/// Корень приложения: маршруты по состоянию сессии и повторная блокировка при возврате из фона.
class AssistantApp extends StatefulWidget {
  const AssistantApp({
    super.key,
    required this.auth,
    required this.overview,
    required this.deadlines,
    required this.charts,
    required this.clock,
    this.readLabel = readDeviceLabel,
    this.releaseCover = releasePrivacyCover,
  });

  final AuthCubit auth;

  /// Запросы «Обзора»; Cubit создаётся на маршруте `/home`.
  final OverviewApi overview;

  /// Запрос «Сроков»; Cubit создаётся на маршруте `/deadlines`.
  final DeadlinesApi deadlines;

  /// Запросы «Графиков»; Cubit каждой карточки создаются на маршруте `/charts`.
  final ChartsApi charts;

  /// Часы приложения: «сегодня» по Москве для плашки «Данные могли устареть». Тесты подставляют свои.
  final AppClock clock;

  /// Название устройства для активации; подменяется в тестах.
  final Future<String> Function() readLabel;

  /// Снимает нативную крышку; подменяется в тестах. Вызывается только после кадра, в котором уже
  /// отражено решение о блокировке.
  final Future<void> Function() releaseCover;

  @override
  State<AssistantApp> createState() => _AssistantAppState();
}

class _AssistantAppState extends State<AssistantApp>
    with WidgetsBindingObserver {
  late final GoRouter _router = buildRouter(
    widget.auth,
    overviewApi: widget.overview,
    deadlinesApi: widget.deadlines,
    chartsApi: widget.charts,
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
        // Решение о блокировке принимается синхронно (состояние сессии меняется до первого `await`),
        // но экран обновится только в следующем кадре. Нативная крышка остаётся, пока кадр не нарисован.
        unawaited(widget.auth.onAppResumed());
        unawaited(_releaseCoverAfterFrames());
      default:
        break;
    }
  }

  /// Снимает крышку после двух кадров: в первом роутер уже ведёт на экран блокировки (или остаётся на
  /// «Обзоре», если блокировка не нужна), второй — запас на то, что кадр дошёл до экрана. Если за это время
  /// приложение снова стало неактивным, крышка нужна дальше и не снимается.
  Future<void> _releaseCoverAfterFrames() async {
    final binding = WidgetsBinding.instance;
    await binding.endOfFrame;
    await binding.endOfFrame;
    if (!mounted || binding.lifecycleState != AppLifecycleState.resumed) return;
    await widget.releaseCover();
  }

  @override
  Widget build(BuildContext context) {
    return RepositoryProvider<AppClock>.value(
      value: widget.clock,
      child: BlocProvider<AuthCubit>.value(
        value: widget.auth,
        child: MaterialApp.router(
          title: 'Ассистент',
          theme: buildAppTheme(),
          darkTheme: buildAppTheme(Brightness.dark),
          // Тему выбирает система телефона, переключателя в приложении нет.
          themeMode: ThemeMode.system,
          builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
            value: systemUiStyleFor(Theme.of(context).brightness),
            child: child ?? const SizedBox.shrink(),
          ),
          routerConfig: _router,
        ),
      ),
    );
  }
}
