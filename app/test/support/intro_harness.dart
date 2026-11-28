import 'package:app/app/app.dart';
import 'package:app/app/money_loader.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/ui/intro/intro_layer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'auth_fixture.dart';
import 'charts_fixture.dart';
import 'clock_fixture.dart';
import 'deadlines_fixture.dart';
import 'overview_fixture.dart';

/// Приложение целиком со слоем приветствия: крышка и «чувствительный экран» пишут события в [events] (вместо нативной стороны).
class IntroApp {
  IntroApp(this.f, this.cubit, this.overview);

  final AuthFixture f;
  final AuthCubit cubit;
  final OverviewFixture overview;

  /// Подтверждения «кадр показан» (`shown`, канал `screenShown`) и публикации «чувствительный экран» (`sensitive:true|false`) по порядку.
  final List<String> events = [];

  List<bool> get published => [
    for (final e in events)
      if (e.startsWith('sensitive:')) e == 'sensitive:true',
  ];
  int get confirms => events.where((e) => e == 'shown').length;
}

const Size introTestSize = Size(390, 844);

/// Слой приветствия (корень) на экране.
Finder get introLayer => find.byKey(introLayerKey);

/// Включает движение (в `flutter_test_config.dart` оно выключено) и возвращает на место после теста.
void enableIntroMotion() {
  final before = moneyLoaderAnimationsEnabled;
  moneyLoaderAnimationsEnabled = true;
  addTearDown(() => moneyLoaderAnimationsEnabled = before);
}

Future<void> ms(WidgetTester tester, int ms) =>
    tester.pump(Duration(milliseconds: ms));

/// Двигает время, пока [finder] не появится (не дольше [maxMs]).
Future<void> until(
  WidgetTester tester,
  Finder finder, {
  int maxMs = 3000,
}) async {
  for (var i = 0; i < maxMs && finder.evaluate().isEmpty; i += 5) {
    await ms(tester, 5);
  }
  expect(finder, findsWidgets, reason: 'не появилось за $maxMs мс');
}

/// Двигает время, пока [finder] не исчезнет.
Future<void> untilGone(
  WidgetTester tester,
  Finder finder, {
  int maxMs = 8000,
}) async {
  for (var i = 0; i < maxMs && finder.evaluate().isNotEmpty; i += 16) {
    await ms(tester, 16);
  }
  expect(finder, findsNothing, reason: 'не ушло за $maxMs мс');
}

Future<IntroApp> pumpIntroApp(
  WidgetTester tester, {
  AuthFixture? fixture,
  OverviewFixture? overview,
  bool resumed = true,
}) async {
  tester.view.physicalSize = introTestSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final f = fixture ?? AuthFixture();
  final o = overview ?? OverviewFixture();
  final cubit = f.cubit();
  addTearDown(cubit.close);
  final app = IntroApp(f, cubit, o);
  await tester.pumpWidget(
    AssistantApp(
      auth: cubit,
      overview: o.api,
      deadlines: DeadlinesFixture().api,
      charts: ChartsFixture().api,
      clock: testClock,
      readLabel: () async => 'x',
      confirmScreen: () async => app.events.add('shown'),
      setCoverSensitive: (v) async => app.events.add('sensitive:$v'),
    ),
  );
  await tester.pump();
  if (resumed) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }
  return app;
}
