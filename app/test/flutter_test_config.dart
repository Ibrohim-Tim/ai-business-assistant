import 'dart:async';

import 'package:app/app/money_loader.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Общая настройка всех тестов в `test/`: индикатор загрузки (`MoneyLoader`) не анимируется, а рисует статичный ₽ без тикера.
/// Иначе вечный цикл анимации не давал бы `pumpAndSettle` закончить на любом экране с загрузкой. Тесты самого индикатора
/// включают анимацию у себя и возвращают настройку (`test/app/money_loader_test.dart`). Сквозные тесты на симуляторе выключают её
/// в `e2eLayer` (`integration_test/support/e2e_support.dart`).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  moneyLoaderAnimationsEnabled = false;
  // Нативной крышки в тестах нет: вызов её канала отвечает сразу. Без заглушки ответ платформы приходит вне поддельного времени
  // теста и приветствие ждало бы свой срок ожидания, пока `pumpAndSettle` уже закончил. Тесты самого канала ставят свой обработчик.
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ibrahim.assistant/privacy_cover'),
          (_) async => null,
        );
  });
  await testMain();
}
