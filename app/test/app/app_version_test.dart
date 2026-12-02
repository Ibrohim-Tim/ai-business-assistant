import 'dart:io';

import 'package:app/app/app_version.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('версия в коде равна version: в pubspec.yaml', () {
    final line = File('pubspec.yaml')
        .readAsLinesSync()
        .firstWhere((l) => l.startsWith('version:'));
    expect(line.trim(), 'version: $appVersion+$appBuild');
  });
}
