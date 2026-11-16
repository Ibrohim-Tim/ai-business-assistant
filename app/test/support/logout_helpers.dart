import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Подтверждает выход в открытом диалоге «Выйти из аккаунта?»: ждёт диалог, нажимает «Выйти», дожидается его закрытия
/// (анимацию закрытия), но не ждёт самого выхода (он может быть в пути).
Future<void> confirmLogoutDialog(WidgetTester tester) async {
  await tester.pumpAndSettle();
  expect(
    find.byKey(const Key('logout-dialog')),
    findsOneWidget,
    reason: 'после «Выйти» открывается подтверждение',
  );
  await tester.tap(find.byKey(const Key('logout-confirm')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

/// Нажимает строку выхода и подтверждает (для тестов, которым подтверждение само по себе не интересно).
Future<void> tapLogoutAndConfirm(WidgetTester tester, Finder row) async {
  await tester.tap(row);
  await confirmLogoutDialog(tester);
}
