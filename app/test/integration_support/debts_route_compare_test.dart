import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/support/debts_checks.dart' show routeComparable;

// Сравнение адреса в шагах слоёв: у ожидаемого без запроса сверяется путь, у ожидаемого с запросом весь адрес.

void main() {
  test(
    'ожидаемый без запроса: запрос ушедшего экрана и пустой «?» не мешают',
    () {
      for (final got in ['/home', '/home?side=suppliers', '/home?']) {
        expect(
          routeComparable(Uri.parse(got), Uri.parse('/home')),
          Uri.parse('/home'),
          reason: got,
        );
      }
    },
  );

  test(
    'ожидаемый с запросом: сверяется весь адрес, другой запрос не проходит',
    () {
      final want = Uri.parse('/home/debts?side=suppliers');
      expect(
        routeComparable(Uri.parse('/home/debts?side=suppliers'), want),
        want,
      );
      expect(
        routeComparable(Uri.parse('/home/debts?side=customers'), want),
        isNot(want),
      );
      expect(routeComparable(Uri.parse('/home/debts'), want), isNot(want));
    },
  );

  test('другой путь не проходит при любом запросе', () {
    expect(
      routeComparable(Uri.parse('/more?x=1'), Uri.parse('/home')),
      isNot(Uri.parse('/home')),
    );
  });
}
