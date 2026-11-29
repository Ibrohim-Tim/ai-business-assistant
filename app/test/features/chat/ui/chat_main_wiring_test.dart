import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// `AssistantApp(chat:)` необязателен (тесты других вкладок его не передают), поэтому настоящий запуск обязан передать его сам:
// без этого вкладка «ИИ» в приложении осталась бы пустой.

void main() {
  test('main.dart передаёт ChatApi в AssistantApp', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(main, contains('chat: ChatApi(client),'));
  });

  test('роутер строит ChatCubit на ChatApi, а без него вкладка пуста', () {
    final router = File('lib/app/router.dart').readAsStringSync();
    expect(router, contains('ChatCubit(api: chatApi)'));
    expect(router, contains("Key('chat-disabled')"));
  });
}
