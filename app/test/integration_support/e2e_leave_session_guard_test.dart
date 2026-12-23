import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Охрана по исходникам: слой, упавший на середине, не оставляет активный токен. Слои на симуляторе в `flutter test` не запускаются, поэтому
// проверяется текст общего каркаса `e2eLayer` и помощника `leaveSession`: при падении после снимка диагностики слой выходит через «Выйти»,
// ошибки и зависание выхода не подменяют причину падения, а сам выход ограничен по времени.

final text = File('integration_test/support/e2e_support.dart')
    .readAsStringSync();

String code(String t) =>
    t.split('\n').map((l) => l.trimLeft().startsWith('//') ? '' : l).join('\n');

String between(String from, String to) {
  final a = text.indexOf(from);
  expect(a, greaterThanOrEqualTo(0), reason: 'нет «$from»');
  final b = text.indexOf(to, a);
  expect(b, greaterThan(a), reason: 'нет «$to» после «$from»');
  return code(text.substring(a, b));
}

void main() {
  test('упавший слой после диагностики выходит из сессии и пробрасывает исходную ошибку', () {
    final layer = between(
      'Future<void> e2eLayer(',
      '/// Помощники одного теста',
    );
    final diagnose = layer.indexOf("await e.diagnose('слой \$layer');");
    final leave = layer.indexOf('await e.leaveSession();');
    final rethrowAt = layer.indexOf('rethrow;');
    expect(diagnose, greaterThanOrEqualTo(0));
    expect(
      leave,
      greaterThan(diagnose),
      reason: 'выход идёт после диагностики',
    );
    expect(
      rethrowAt,
      greaterThan(leave),
      reason: 'ошибка слоя пробрасывается после выхода',
    );
    expect(layer, contains('on Object {'));
  });

  test('выход после падения ограничен по времени и не бросает', () {
    final body = between(
      'Future<void> leaveSession() async {',
      '/// Выход из приложения. Признак входа',
    );
    expect(
      body,
      contains('logoutIfLoggedIn().timeout(const Duration(seconds: 40))'),
    );
    expect(body, contains('} on Object {'));
    expect(body, contains('WARN после падения слоя выйти не удалось'));
    expect(body, isNot(contains('rethrow')));
    expect(body, isNot(contains('fail(')));
  });

  test('успешный слой не вызывает выход из каркаса: выход остаётся шагом самого слоя', () {
    final layer = between(
      'Future<void> e2eLayer(',
      '/// Помощники одного теста',
    );
    expect('leaveSession'.allMatches(layer).length, 1);
  });
}
