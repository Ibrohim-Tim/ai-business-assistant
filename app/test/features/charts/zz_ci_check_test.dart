import 'package:flutter_test/flutter_test.dart';

// Временная проверка «CI итог»: заведомо падающий тест, в main не попадает.
void main() {
  test('заведомо падает', () {
    expect(1, 2);
  });
}
