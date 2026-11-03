import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/main.dart';

void main() {
  testWidgets('приложение запускается и показывает пустой экран', (
    tester,
  ) async {
    await tester.pumpWidget(const AssistantApp());

    expect(find.byType(Scaffold), findsOneWidget);
  });
}
