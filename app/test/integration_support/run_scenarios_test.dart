import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../../integration_test/support/e2e_support.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('runScenarios: независимость, SKIP, итоговое падение', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => null,
        );
    await tester.pumpWidget(const SizedBox.shrink());
    final e = E2e(tester, binding, layer: 'zz');
    final ran = <String>[];
    var prepared = 0;
    Object? error;
    try {
      await e.runScenarios(prepare: () async => prepared++, [
        Scenario('A1 первый', () async => ran.add('A1')),
        Scenario('A2 падает', () async {
          ran.add('A2');
          fail('нарочно');
        }),
        Scenario('A3 пропуск', () async => ran.add('A3'), skip: 'причина'),
        Scenario('A4 после падения', () async => ran.add('A4')),
      ]);
    } on Object catch (x) {
      error = x;
    }
    expect(ran, ['A1', 'A2', 'A4']);
    expect(prepared, 3, reason: 'prepare перед каждым выполняемым сценарием');
    expect(error, isA<TestFailure>());
    expect((error as TestFailure).message, contains('A2'));
    expect(error.message, isNot(contains('A4')));
  });

  testWidgets('runScenarios: setup упал — остальные SKIP', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => null,
        );
    await tester.pumpWidget(const SizedBox.shrink());
    final e = E2e(tester, binding, layer: 'zz');
    final ran = <String>[];
    Object? error;
    try {
      await e.runScenarios(
        setup: () async => fail('setup'),
        prepare: () async {},
        [Scenario('B1 x', () async => ran.add('B1'))],
      );
    } on Object catch (x) {
      error = x;
    }
    expect(ran, isEmpty);
    expect(error, isA<TestFailure>());
  });
}
