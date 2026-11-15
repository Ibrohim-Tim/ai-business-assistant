import 'package:flutter/material.dart';

import '../../../app/money_loader.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: MoneyLoader(size: 36)));
  }
}
