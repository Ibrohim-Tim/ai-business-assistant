import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/brand_transitions.dart';
import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/app/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/roboto.dart';
import 'shell_test.dart' show nav, pumpShell;

// Этап Б2 на настоящем приложении: переходы подключены в роутер и тему (отдельные части проверяет transitions_test.dart).

void main() {
  setUpAll(loadRoboto);

  testWidgets('смена вкладки: на кадре 0 видны обе, в конце только новая', (
    tester,
  ) async {
    await pumpShell(tester);
    expect(find.text('Главное сегодня'), findsOneWidget);
    final before = moneyLoaderAnimationsEnabled;
    moneyLoaderAnimationsEnabled = true;
    addTearDown(() => moneyLoaderAnimationsEnabled = before);
    await tester.tap(nav('Сроки'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(
      find.text('Главное сегодня'),
      findsOneWidget,
      reason: 'прежняя вкладка остаётся под новой, пока та проступает',
    );
    expect(find.text('Ближайшие сроки из вашего списка'), findsOneWidget);
    await tester.pump(tabSwitchFade + const Duration(milliseconds: 20));
    await tester.pump();
    expect(
      find.text('Главное сегодня'),
      findsNothing,
      reason: 'после смены прежняя вкладка скрыта',
    );
    expect(find.text('Ближайшие сроки из вашего списка'), findsOneWidget);
  });

  testWidgets('тема приложения: сдвиг iOS для страниц на любой платформе', (
    tester,
  ) async {
    await pumpShell(tester);
    final theme = Theme.of(tester.element(find.byType(AppShell)));
    for (final p in TargetPlatform.values) {
      expect(
        theme.pageTransitionsTheme.builders[p],
        isA<SlidePageTransitionsBuilder>(),
        reason: '$p',
      );
    }
  });

  testWidgets('«Уменьшить движение»: страницы открываются кросс-фейдом', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await pumpShell(tester);
    final theme = Theme.of(tester.element(find.byType(AppShell)));
    for (final p in TargetPlatform.values) {
      expect(
        theme.pageTransitionsTheme.builders[p],
        isA<FadePageTransitionsBuilder>(),
        reason: '$p',
      );
    }
  });
}
