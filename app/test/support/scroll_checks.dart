import 'package:app/app/money_loader.dart';
import 'package:app/app/skeleton.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

// Прокрутка списка, как на iPhone (BouncingScrollPhysics): вниз от начала до конца с отскоком, назад до начала с отскоком. На
// каждом кадре проверяется, что список не уходит в загрузку (ни заглушки, ни индикатора, ни кружка вытягивания), а в конце, что
// новых запросов к серверу не было.

/// Выполняет [body] как на iPhone (прокрутка с отскоком; в тестах по умолчанию Android с жёсткими краями) и возвращает платформу:
/// отметка платформы должна быть снята до конца самого теста.
Future<void> onIos(Future<void> Function() body) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

/// Состояние загрузки сейчас на экране: заглушка, индикатор MoneyLoader (в том числе в кружке обновления). Со стрелкой кружок
/// вытягивания допустим, когда палец тянет список вниз от начала ([allowPullArrow]); при обычной прокрутке его нет совсем.
String? loadingOnScreen({bool allowPullArrow = false}) {
  if (find.byType(Skeleton).evaluate().isNotEmpty) return 'заглушка';
  if (find.byType(MoneyLoader).evaluate().isNotEmpty) return 'MoneyLoader';
  if (!allowPullArrow &&
      find.byKey(const Key('pull-refresh-circle')).evaluate().isNotEmpty) {
    return 'кружок обновления';
  }
  return null;
}

/// Проверяет, что список прокручивается с отскоком, как на iPhone (иначе тесты прокрутки ничего не доказывают).
void expectBouncing(WidgetTester tester, Finder list) {
  final physics = tester
      .state<ScrollableState>(
        find.descendant(of: list, matching: find.byType(Scrollable)).first,
      )
      .position
      .physics;
  expect(
    physics.toString(),
    contains('BouncingScrollPhysics'),
    reason: 'список должен прокручиваться с отскоком (iOS)',
  );
}

/// Сдвиг прокрутки списка от начала.
double offsetOf(WidgetTester tester, Finder list) => tester
    .state<ScrollableState>(
      find.descendant(of: list, matching: find.byType(Scrollable)).first,
    )
    .position
    .pixels;

/// Мгновенно возвращает список к началу (без жеста: настоящее вытягивание этим не имитируется).
void jumpToStart(WidgetTester tester, Finder list) => tester
    .state<ScrollableState>(
      find.descendant(of: list, matching: find.byType(Scrollable)).first,
    )
    .position
    .jumpTo(0);

/// Листает [list] вниз от начала шагами, броском до конца с отскоком и броском назад до начала с отскоком, затем ещё раз вниз
/// от начала. На каждом кадре проверяет [loadingOnScreen]; после всего убеждается, что запросов к [apis] не было.
Future<void> scrollDownAndBackWithoutLoading(
  WidgetTester tester, {
  required List<Object> apis,
  Finder? list,
}) async {
  final target = list ?? find.byType(ListView).first;
  expectBouncing(tester, target);
  expect(loadingOnScreen(), isNull, reason: 'до прокрутки');
  for (final api in apis) {
    clearInteractions(api);
  }
  var frame = 0;
  var allowArrow = false;
  void check(String where) {
    frame++;
    expect(
      loadingOnScreen(allowPullArrow: allowArrow),
      isNull,
      reason: '$where (кадр $frame): при прокрутке нельзя уходить в загрузку',
    );
  }

  Future<void> frames(String where, int n) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      check(where);
    }
  }

  // вниз от начала шагами пальца (список едет вверх)
  for (var i = 0; i < 6; i++) {
    await tester.drag(target, const Offset(0, -120));
    check('шаг вниз $i');
    await frames('шаг вниз $i', 4);
  }
  // бросок до конца, отскок от конца
  await tester.fling(target, const Offset(0, -4000), 5000);
  await frames('бросок вниз', 150);
  // бросок назад до начала, отскок от начала (если список не доехал до конца, бросок вниз у самого начала был бы настоящим
  // вытягиванием, поэтому он только из прокрученного положения)
  if (offsetOf(tester, target) > 1) {
    await tester.fling(target, const Offset(0, 4000), 5000);
    await frames('бросок вверх', 150);
  }
  // ещё раз от самого начала вниз и обратно маленькими шагами
  for (var i = 0; i < 3; i++) {
    await tester.drag(target, const Offset(0, -60));
    await frames('второй заход вниз $i', 3);
  }
  for (var i = 0; i < 3; i++) {
    await tester.drag(target, const Offset(0, 60));
    await frames('второй заход вверх $i', 3);
  }
  // дальше палец может тянуть список вниз от начала: стрелка кружка допустима, но не индикатор и не заглушка
  allowArrow = true;
  // как пальцем: от начала списка вниз (палец вверх), отпустили, подождали кадры; потом от начала чуть вниз и обратно
  for (final moves in <List<double>>[
    [-100],
    [-5, 5],
    [-30, 60, -30],
  ]) {
    jumpToStart(tester, target);
    await frames('возврат к началу', 5);
    final g = await tester.startGesture(tester.getCenter(target));
    for (final dy in moves) {
      await g.moveBy(Offset(0, dy));
      check('жест $moves');
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await frames('после жеста $moves', 200);
  }
  await tester.pumpAndSettle();
  expect(
    loadingOnScreen(),
    isNull,
    reason: 'после прокрутки',
  ); // стрелки к концу тоже нет
  for (final api in apis) {
    verifyNoMoreInteractions(api);
  }
}
