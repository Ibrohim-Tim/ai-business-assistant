import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Face ID: без `NSFaceIDUsageDescription` iOS не показывает системное разрешение и запрос биометрии заканчивается ошибкой. Ключ
// нужен в обоих плистах (`Info.plist` для release и `Info-Debug.plist` для debug и profile), текст не пустой и написан по-русски.
// Проверка статическая (по исходникам проекта).

String _read(String path) => File(path).readAsStringSync();

String? _value(String plist, String key) =>
    RegExp('<key>$key</key>\\s*<string>([^<]*)</string>')
        .firstMatch(plist)
        ?.group(1);

void main() {
  for (final path in ['ios/Runner/Info.plist', 'ios/Runner/Info-Debug.plist']) {
    test('$path: есть NSFaceIDUsageDescription с русским пояснением', () {
      final text = _value(_read(path), 'NSFaceIDUsageDescription');
      expect(text, isNotNull, reason: 'ключа нет');
      expect(text!.trim(), isNotEmpty);
      expect(
        RegExp(r'[А-Яа-яЁё]').hasMatch(text),
        isTrue,
        reason: 'пояснение для собственника на русском',
      );
    });
  }

  test('положительный контроль: поиск ключа находит заведомо существующий', () {
    expect(_value(_read('ios/Runner/Info.plist'), 'CFBundleName'), isNotNull);
    expect(_value(_read('ios/Runner/Info.plist'), 'NoSuchKeyAnywhere'), isNull);
  });
}
