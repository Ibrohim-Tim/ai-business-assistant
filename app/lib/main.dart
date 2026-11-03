import 'package:flutter/material.dart';

void main() {
  runApp(const AssistantApp());
}

/// Временный корень приложения: пустой экран. Настоящий корень (роутер, DI) появится на следующих этапах.
class AssistantApp extends StatelessWidget {
  const AssistantApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: 'Ассистент',
      home: Scaffold(body: SizedBox.shrink()),
    );
  }
}
