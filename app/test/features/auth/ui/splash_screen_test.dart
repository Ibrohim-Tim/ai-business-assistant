import 'package:app/app/money_loader.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/auth/ui/splash_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Заставка: один индикатор MoneyLoader по центру экрана, крупный (72 pt), для чтения с экрана одна подпись «Загрузка».

final ThemeData _theme = buildAppTheme();

Widget host({double scale = 1.0}) => MaterialApp(
  theme: _theme,
  home: MediaQuery(
    data: MediaQueryData(
      size: const Size(402, 874),
      textScaler: TextScaler.linear(scale),
    ),
    child: const SplashScreen(),
  ),
);

void main() {
  testWidgets('индикатор 72 pt ровно по центру экрана', (tester) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host());
    final loader = find.byType(MoneyLoader);
    expect(loader, findsOneWidget);
    expect(tester.getSize(loader), const Size.square(72));
    expect(tester.widget<MoneyLoader>(loader).size, moneyLoaderSizeScreen);
    expect(tester.getCenter(loader).dx, closeTo(402 / 2, 0.5));
    expect(tester.getCenter(loader).dy, closeTo(874 / 2, 0.5));
  });

  testWidgets('крупный шрифт: индикатор растёт, но не больше 96 pt', (
    tester,
  ) async {
    for (final scale in [1.0, 1.25, 2.0, 3.1176]) {
      await tester.pumpWidget(host(scale: scale));
      final side = tester.getSize(find.byType(MoneyLoader)).width;
      expect(side, inInclusiveRange(72, 96), reason: 'масштаб $scale');
    }
  });

  testWidgets('для чтения с экрана одна подпись «Загрузка»', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(host());
    expect(find.bySemanticsLabel(moneyLoaderLabel), findsOneWidget);
    handle.dispose();
  });
}
