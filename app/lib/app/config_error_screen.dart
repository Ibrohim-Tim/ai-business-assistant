import 'package:flutter/material.dart';

import '../core/config/api_config.dart';
import 'brand.dart';
import 'theme.dart';

/// Экран ошибки сборки: адрес сервера не принят. Значение адреса не показывается.
class ConfigErrorApp extends StatelessWidget {
  const ConfigErrorApp({super.key, required this.problem});

  final ApiConfigProblem problem;

  static String message(ApiConfigProblem problem) => switch (problem) {
    ApiConfigProblem.missingInRelease =>
      'В сборке не задан адрес сервера (API_BASE_URL).',
    ApiConfigProblem.missingInProfile =>
      'В профильной сборке (profile) не задан адрес сервера (API_BASE_URL): '
          'на устройстве 127.0.0.1 — это само устройство.',
    ApiConfigProblem.notHttpsInRelease =>
      'Адрес сервера в рабочей сборке должен начинаться с https://.',
    ApiConfigProblem.invalid => 'Адрес сервера задан неверно: нужен вид https://хост[:порт] без пути и параметров.',
    ApiConfigProblem.cleartextNotAllowed =>
      'В отладочной сборке http:// разрешён только для localhost и локальной сети. '
          'Для остальных адресов используйте https://.',
  };

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: appName,
      // Тема та же, что у приложения, и тоже по системной (светлая или тёмная).
      theme: buildAppTheme(),
      darkTheme: buildAppTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.settings_suggest_outlined, size: 64),
                  const SizedBox(height: 16),
                  const Text(
                    'Приложение не настроено',
                    style: TextStyle(fontSize: 20),
                  ),
                  const SizedBox(height: 8),
                  Text(message(problem), textAlign: TextAlign.center),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
