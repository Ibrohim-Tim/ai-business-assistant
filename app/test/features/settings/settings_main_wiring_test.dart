import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Страж: приложение читает настройки до первого кадра и передаёт их в `AssistantApp`, иначе тёмная тема мигала бы светлой.
void main() {
  test('main читает настройки до runApp и передаёт их приложению', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(
      main,
      contains('await SettingsCubit.restore(PreferencesSettingsStore())'),
    );
    expect(main, contains('settings: settings,'));
    expect(
      main.indexOf('SettingsCubit.restore'),
      lessThan(main.indexOf('startApp(settings: settings)')),
    );
  });
}
