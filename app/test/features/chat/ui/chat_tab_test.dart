import 'package:app/app/router.dart';
import 'package:app/app/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../../app/shell_test.dart'
    show isSelected, maxIosScale, nav, openTab, pumpShell;
import '../../../support/chat_fixture.dart';
import '../../../support/roboto.dart';

// Вкладка «ИИ»: настоящая вкладка в панели и маршрут `/ai` с экраном чата (подробные проверки экрана в chat_screen_test.dart).

void main() {
  setUpAll(loadRoboto);

  testWidgets('вкладка «ИИ» открывает экран чата, панель остаётся', (
    tester,
  ) async {
    await pumpShell(tester, chat: ChatFixture());
    expect(find.byKey(const Key('chat-screen')), findsNothing);
    await openTab(tester, 'ИИ');
    expect(find.byKey(const Key('chat-screen')), findsOneWidget);
    expect(find.byKey(const Key('chat-greeting')), findsOneWidget);
    expect(find.byType(AppNavBar), findsOneWidget);
    expect(find.text('Главное сегодня'), findsNothing);
    final router = GoRouter.of(tester.element(find.byType(AppNavBar)));
    expect(router.state.matchedLocation, aiPath);
  });

  testWidgets('«ИИ» помечена выбранной, остальные нет; возврат на «Обзор»', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpShell(tester);
    await openTab(tester, 'ИИ');
    expect(isSelected(tester, 'ИИ'), isTrue);
    for (final l in ['Обзор', 'Графики', 'Сроки', 'Ещё']) {
      expect(isSelected(tester, l), isFalse, reason: l);
    }
    await openTab(tester, 'Обзор');
    expect(isSelected(tester, 'Обзор'), isTrue);
    expect(isSelected(tester, 'ИИ'), isFalse);
    expect(find.text('Главное сегодня'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('вкладка «ИИ» читается «Спросить ИИ», подпись на экране «ИИ»', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpShell(tester);
    final data = tester.getSemantics(nav('ИИ')).getSemanticsData();
    expect(data.label, 'Спросить ИИ');
    expect(data.flagsCollection.isButton, isTrue);
    // видимая подпись прежняя, по буквам её не подменяют
    expect(
      find.descendant(of: nav('ИИ'), matching: find.text('ИИ')),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('повторный тап по «ИИ» экран не ломает', (tester) async {
    await pumpShell(tester, chat: ChatFixture());
    await openTab(tester, 'ИИ');
    await openTab(tester, 'ИИ');
    expect(find.byKey(const Key('chat-screen')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final scale in const [1.0, 2.0, maxIosScale]) {
    testWidgets('экран чата на масштабе $scale без переполнения', (
      tester,
    ) async {
      await pumpShell(tester, textScale: scale, chat: ChatFixture());
      await openTab(tester, 'ИИ');
      expect(find.byKey(const Key('chat-greeting')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
