import 'package:flutter/material.dart';

import '../../../app/theme.dart';

/// Плитка-значок приложения (макет: 56 × 56, радиус 16, акцентный цвет): украшение, в дереве семантики её нет.
class AppLogoTile extends StatelessWidget {
  const AppLogoTile({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: AppColors.accent,
        borderRadius: BorderRadius.circular(16),
      ),
      child: const Icon(Icons.bar_chart_rounded, size: 28, color: Colors.white),
    ),
  );
}

/// Экран-состояние по центру: круглый значок, заголовок или текст, кнопка (блокировка, нет связи). Содержимое
/// прокручивается, поэтому при крупном шрифте и на малой высоте ничего не обрезается.
class StateView extends StatelessWidget {
  const StateView({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.iconBackground,
    required this.children,
  });

  final IconData icon;
  final Color iconColor;
  final Color iconBackground;

  /// Всё под значком: заголовок, пояснение, кнопка или индикатор.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: screenPadding),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: ExcludeSemantics(
                          child: Container(
                            width: 72,
                            height: 72,
                            decoration: BoxDecoration(
                              color: iconBackground,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(icon, size: 34, color: iconColor),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      ...children,
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
