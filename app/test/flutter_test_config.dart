import 'dart:async';

import 'package:app/app/money_loader.dart';

/// Общая настройка всех тестов в `test/`: индикатор загрузки (`MoneyLoader`) не анимируется, а рисует статичный ₽ без тикера.
/// Иначе вечный цикл анимации не давал бы `pumpAndSettle` закончить на любом экране с загрузкой. Тесты самого индикатора
/// включают анимацию у себя и возвращают настройку (`test/app/money_loader_test.dart`). Сквозные тесты на симуляторе выключают её
/// в `e2eLayer` (`integration_test/support/e2e_support.dart`).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  moneyLoaderAnimationsEnabled = false;
  await testMain();
}
