import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// main() и startApp тестом не запустить (настоящее хранилище, сеть), поэтому проводку часов проверяет разбор исходника: одни и те же
// часы получают сессия и экраны, а без параметра берутся системные (не прямой вызов времени).

void main() {
  final main = File('lib/main.dart').readAsStringSync();
  final app = File('lib/app/app.dart').readAsStringSync();

  test('startApp: параметр clock или системные часы, одни и те же часы сессии и экранов', () {
    expect(main, contains('final now = clock ?? systemNow;'));
    expect(main, contains('clock: now,'), reason: 'сессия');
    expect(main, contains('clock: AppClock(now),'), reason: 'экраны');
  });

  test(
    'AssistantApp раздаёт часы экранам через RepositoryProvider<AppClock>',
    () {
      expect(app, contains('RepositoryProvider<AppClock>.value('));
      expect(app, contains('value: widget.clock,'));
      expect(app, contains('required this.clock,'));
    },
  );

  test('AuthCubit без параметра берёт systemNow, а не DateTime.now', () {
    final cubit = File('lib/features/auth/bloc/auth_cubit.dart')
        .readAsStringSync();
    expect(cubit, contains('_clock = clock ?? systemNow,'));
  });
}
