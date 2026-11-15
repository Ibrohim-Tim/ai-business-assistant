// ignore_for_file: deprecated_member_use
// (семантику в тестах отдаёт только `binding.pipelineOwner`: у корневого владельца `semanticsOwner` пуст)
import 'dart:async';

import 'package:app/app/money_loader.dart';
import 'package:app/app/pull_to_refresh.dart';
import 'package:app/app/skeleton.dart';
import 'package:app/app/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/scroll_checks.dart';

// «Потяни для обновления»: жест штатный (RefreshIndicator.noSpinner, порог стандартный), кружок рисуем сами: стрелка ↓ сразу и пропорционально
// ходу, на пороге ↑ и лёгкая вибрация, после отпускания индикатор, в конце плавно гаснет. Жесты «пальцем» на iOS-физике (отскок).

Widget host(
  Future<void> Function() onRefresh, {
  double scale = 1.0,
  int rows = 5,
  bool disableAnimations = false,
}) => MaterialApp(
  theme: buildAppTheme(), // платформа берётся в момент сборки (внутри onIos — iOS), а не при загрузке файла
  home: MediaQuery(
    data: MediaQueryData(
      textScaler: TextScaler.linear(scale),
      disableAnimations: disableAnimations,
    ),
    child: Scaffold(
      body: PullToRefresh(
        onRefresh: onRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            for (var i = 0; i < rows; i++)
              SizedBox(height: 80, child: Text('строка $i')),
          ],
        ),
      ),
    ),
  ),
);

final Finder circle = find.byKey(const Key('pull-refresh-circle'));
final Finder arrow = find.byKey(const Key('pull-refresh-arrow'));
final Finder loader = find.byKey(const Key('pull-refresh-loader'));

/// Сколько списка вытянуто вниз от начала (pt) и порог для списка высотой 600 (тестовый экран): шестая часть.
double pulled(WidgetTester tester) => -tester
    .state<ScrollableState>(find.byType(Scrollable).first)
    .position
    .pixels;
const double threshold =
    100; // шестая часть окна 600 pt, записана числом, а не из кода

double opacityOfCircle(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(
      find.ancestor(of: circle, matching: find.byType(AnimatedOpacity)),
    )
    .opacity;

/// Прозрачность кружка на экране прямо сейчас (во время гашения идёт от 1 к 0).
double shownOpacity(WidgetTester tester) => tester
    .widget<FadeTransition>(
      find.descendant(
        of: find.byType(AnimatedOpacity),
        matching: find.byType(FadeTransition),
      ),
    )
    .opacity
    .value;

double turnsOfArrow(WidgetTester tester) =>
    tester.widget<AnimatedRotation>(arrow).turns;

List<String> recordHaptics(WidgetTester tester) {
  final calls = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        calls.add('${call.arguments}');
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return calls;
}

Future<void> frames(WidgetTester tester, int n) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// Палец у начала списка (рядом с серединой экрана).
Future<TestGesture> finger(WidgetTester tester) =>
    tester.startGesture(tester.getCenter(find.byType(ListView)));

/// Тянем (шагами по 4 pt), пока ход списка не станет не меньше [target] pt.
Future<void> pullTo(WidgetTester tester, TestGesture g, double target) async {
  for (var i = 0; i < 400 && pulled(tester) < target; i++) {
    await g.moveBy(const Offset(0, 4));
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(pulled(tester), greaterThanOrEqualTo(target));
}

void main() {
  testWidgets(
    'внутри обычный RefreshIndicator без кольца (noSpinner): ни кольца, ни кружка, пока не тянули',
    (tester) async {
      await tester.pumpWidget(host(() async {}));
      expect(find.byType(RefreshIndicator), findsOneWidget);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      expect(circle, findsNothing);
      expect(find.byType(MoneyLoader), findsNothing);
    },
  );

  group('iOS (с отскоком): прокрутка вниз от начала ничего не показывает и не запускает', () {
    for (final rows in [5, 30]) {
      testWidgets(
        'листаем вниз от начала (палец вверх), туда и обратно, бросками, список из $rows строк: обновления нет, кружка нет ни на одном кадре',
        (tester) async {
          await onIos(() async {
            var calls = 0;
            await tester.pumpWidget(
              host(() async {
                calls++;
              }, rows: rows),
            );
            // палец уходит вверх (содержимое едет вверх): кружка нет совсем
            for (final moves in <List<double>>[
              [-100],
              [-300],
              [-10, -10, -10],
              [-200, -200],
            ]) {
              expectBouncing(tester, find.byType(ListView));
              jumpToStart(tester, find.byType(ListView));
              await tester.pump();
              final g = await finger(tester);
              for (final dy in moves) {
                await g.moveBy(Offset(0, dy));
                await tester.pump(const Duration(milliseconds: 16));
                expect(circle, findsNothing, reason: 'жест $moves');
              }
              await g.up();
              for (var i = 0; i < 200; i++) {
                await tester.pump(const Duration(milliseconds: 16));
                expect(circle, findsNothing, reason: 'жест $moves, кадр $i');
              }
              expect(calls, 0, reason: 'жест $moves не должен обновлять');
            }
            // туда и обратно и небольшое вытягивание: обновления нет, после жеста кружка нет
            for (final moves in <List<double>>[
              [-5, 5],
              [-30, 60, -30],
              [-60, 20, 20, 20],
              [-200, 200, -200, 200],
              [50],
            ]) {
              jumpToStart(tester, find.byType(ListView));
              await tester.pump();
              final g = await finger(tester);
              for (final dy in moves) {
                await g.moveBy(Offset(0, dy));
                await tester.pump(const Duration(milliseconds: 16));
              }
              await g.up();
              await frames(tester, 200);
              expect(calls, 0, reason: 'жест $moves не должен обновлять');
              expect(circle, findsNothing, reason: 'жест $moves, после');
            }
            if (rows > 10) {
              await tester.fling(
                find.byType(ListView),
                const Offset(0, -4000),
                5000,
              );
              for (var i = 0; i < 150; i++) {
                await tester.pump(const Duration(milliseconds: 16));
                expect(circle, findsNothing);
              }
              await tester.fling(
                find.byType(ListView),
                const Offset(0, 4000),
                5000,
              );
              for (var i = 0; i < 150; i++) {
                await tester.pump(const Duration(milliseconds: 16));
                expect(circle, findsNothing);
              }
            }
            expect(calls, 0);
          });
        },
      );
    }
  });

  group('iOS (с отскоком): кружок вытягивания', () {
    testWidgets(
      'виден при малом ходе: стрелка ↓ сразу, прозрачность и сдвиг пропорциональны ходу',
      (tester) async {
        await onIos(() async {
          await tester.pumpWidget(host(() async {}));
          final g = await finger(tester);
          await g.moveBy(const Offset(0, 8));
          await tester.pump(const Duration(milliseconds: 16));
          expect(circle, findsOneWidget);
          expect(arrow, findsOneWidget);
          expect(loader, findsNothing);
          expect(turnsOfArrow(tester), 0);
          expect(tester.getSize(circle), const Size.square(48));
          final p0 = pulled(tester);
          expect(p0, greaterThan(0));
          expect(p0, lessThan(threshold / 2), reason: 'малый ход');
          // прозрачность = ход / порог, верх кружка уходит за край и опускается к 8 pt
          expect(opacityOfCircle(tester), closeTo(p0 / threshold, 0.02));
          expect(opacityOfCircle(tester), greaterThan(0));
          expect(
            tester.getTopLeft(circle).dy,
            closeTo(8 - (1 - p0 / threshold) * (48 + 8), 1.0),
          );
          // дальше: чем больше ход, тем непрозрачнее и ниже, без рывков и без выхода за 1 и за 8 pt
          var lastOpacity = opacityOfCircle(tester);
          var lastTop = tester.getTopLeft(circle).dy;
          for (var i = 0; i < 400 && pulled(tester) < threshold + 2; i++) {
            await g.moveBy(const Offset(0, 4));
            await tester.pump(const Duration(milliseconds: 16));
            final o = opacityOfCircle(tester);
            final top = tester.getTopLeft(circle).dy;
            expect(o, greaterThanOrEqualTo(lastOpacity));
            expect(o, lessThanOrEqualTo(1));
            expect(top, greaterThanOrEqualTo(lastTop - 0.001));
            expect(top, lessThanOrEqualTo(8.001));
            expect(
              o - lastOpacity,
              lessThan(0.15),
              reason: 'без рывков: шаг пальца 4 pt',
            );
            lastOpacity = o;
            lastTop = top;
          }
          expect(lastOpacity, 1);
          expect(lastTop, closeTo(8, 0.01));
          await g.up();
          await tester.pumpAndSettle();
        });
      },
    );

    testWidgets(
      'на пороге стрелка разворачивается в ↑ и один раз срабатывает вибрация; вернули палец выше порога — стрелка обратно; снова за порог — ещё одна вибрация',
      (tester) async {
        await onIos(() async {
          final haptics = recordHaptics(tester);
          await tester.pumpWidget(host(() async {}));
          final g = await finger(tester);
          // до порога: ↓, вибрации нет
          while (pulled(tester) < threshold - 8) {
            await g.moveBy(const Offset(0, 4));
            await tester.pump(const Duration(milliseconds: 16));
            if (pulled(tester) < threshold - 1) {
              expect(turnsOfArrow(tester), 0);
            }
          }
          expect(haptics, isEmpty);
          // за порог: ↑, ровно одна вибрация
          await pullTo(tester, g, threshold + 2);
          await tester.pump(const Duration(milliseconds: 200));
          expect(turnsOfArrow(tester), 0.5);
          expect(haptics, ['HapticFeedbackType.selectionClick']);
          // дальше тянем: вибрации больше нет
          for (var i = 0; i < 10; i++) {
            await g.moveBy(const Offset(0, 4));
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(turnsOfArrow(tester), 0.5);
          expect(haptics.length, 1);
          // вернули ниже порога: стрелка обратно, вибрации не прибавилось
          while (pulled(tester) > threshold - 10) {
            await g.moveBy(const Offset(0, -4));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await tester.pump(const Duration(milliseconds: 200));
          expect(turnsOfArrow(tester), 0);
          expect(haptics.length, 1);
          // снова за порог: ещё одна
          await pullTo(tester, g, threshold + 2);
          await tester.pump(const Duration(milliseconds: 200));
          expect(turnsOfArrow(tester), 0.5);
          expect(haptics.length, 2);
          await g.up();
          await tester.pumpAndSettle();
        });
      },
    );

    testWidgets(
      'порог совпадает с настоящим срабатыванием: чуть меньше порога обновления нет, чуть больше есть',
      (tester) async {
        await onIos(() async {
          for (final over in [false, true]) {
            var calls = 0;
            final done = Completer<void>();
            await tester.pumpWidget(const SizedBox());
            await tester.pumpWidget(
              host(() {
                calls++;
                return done.future;
              }),
            );
            final g = await finger(tester);
            await pullTo(tester, g, over ? threshold + 3 : threshold - 12);
            if (!over) {
              expect(pulled(tester), lessThan(threshold - 1));
            }
            await g.up();
            await frames(tester, 80);
            expect(
              calls,
              over ? 1 : 0,
              reason: over ? 'за порогом' : 'до порога',
            );
            done.complete();
            await tester.pumpAndSettle();
          }
        });
      },
    );

    testWidgets(
      'отпустили за порогом: вместо стрелки MoneyLoader, список на месте, данных не убыло, заглушек нет, обновление один раз; после ответа кружок плавно гаснет',
      (tester) async {
        await onIos(() async {
          final handle = tester.ensureSemantics();
          final done = Completer<void>();
          var calls = 0;
          await tester.pumpWidget(
            host(() {
              calls++;
              return done.future;
            }),
          );
          final g = await finger(tester);
          await pullTo(tester, g, threshold + 20);
          expect(arrow, findsOneWidget);
          await g.up();
          // индикатор сразу после отпускания, не дожидаясь начала обновления (оно начинается через ~150 мс)
          await frames(tester, 3);
          expect(loader, findsOneWidget);
          expect(arrow, findsNothing);
          await frames(tester, 30);
          expect(calls, 1);
          expect(arrow, findsNothing);
          expect(loader, findsOneWidget);
          expect(
            tester.getSize(loader),
            const Size.square(moneyLoaderSizePull),
          );
          // кружок наверху по центру, полностью непрозрачный
          final screen = tester.getRect(find.byType(Scaffold));
          expect(tester.getSize(circle), const Size.square(48));
          expect(tester.getCenter(circle).dx, closeTo(screen.center.dx, 0.5));
          expect(tester.getTopLeft(circle).dy, closeTo(8, 0.5));
          expect(opacityOfCircle(tester), 1);
          // список на месте и вернулся к началу, данные есть, заглушек нет
          expect(find.text('строка 0'), findsOneWidget);
          expect(find.text('строка 4'), findsOneWidget);
          expect(find.byType(Skeleton), findsNothing);
          await frames(tester, 80);
          expect(pulled(tester), closeTo(0, 0.5));
          // для чтения с экрана одна подпись «Обновление», подписи «Загрузка» от индикатора нет
          expect(find.bySemanticsLabel(pullRefreshLabel), findsOneWidget);
          expect(find.bySemanticsLabel(moneyLoaderLabel), findsNothing);
          // ответ пришёл: кружок гаснет не рывком
          done.complete();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 16));
          await tester.pump(const Duration(milliseconds: 100));
          expect(circle, findsOneWidget);
          expect(shownOpacity(tester), greaterThan(0));
          expect(shownOpacity(tester), lessThan(1));
          await tester.pumpAndSettle();
          expect(circle, findsNothing);
          expect(calls, 1);
          expect(find.text('строка 0'), findsOneWidget);
          handle.dispose();
        });
      },
    );

    testWidgets(
      'отпустили до порога: обновления нет, MoneyLoader не показывался, кружок ушёл вместе со списком',
      (tester) async {
        await onIos(() async {
          var calls = 0;
          await tester.pumpWidget(
            host(() async {
              calls++;
            }),
          );
          final g = await finger(tester);
          await pullTo(tester, g, threshold - 40);
          expect(circle, findsOneWidget);
          await g.up();
          for (var i = 0; i < 200; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            expect(loader, findsNothing);
          }
          expect(calls, 0);
          expect(circle, findsNothing);
        });
      },
    );

    testWidgets(
      'дотянули за порог, вернули палец выше порога и отпустили: стрелка вернулась в ↓, обновления нет',
      (tester) async {
        await onIos(() async {
          var calls = 0;
          await tester.pumpWidget(
            host(() async {
              calls++;
            }),
          );
          final g = await finger(tester);
          await pullTo(tester, g, threshold + 30);
          await tester.pump(const Duration(milliseconds: 200));
          expect(turnsOfArrow(tester), 0.5);
          while (pulled(tester) > threshold - 25) {
            await g.moveBy(const Offset(0, -4));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await tester.pump(const Duration(milliseconds: 200));
          expect(turnsOfArrow(tester), 0);
          await g.up();
          for (var i = 0; i < 200; i++) {
            await tester.pump(const Duration(milliseconds: 16));
            expect(loader, findsNothing);
          }
          expect(calls, 0);
          expect(circle, findsNothing);
        });
      },
    );

    testWidgets(
      '«Уменьшить движение»: стрелка меняется мгновенно, MoneyLoader статичный, кружок исчезает сразу',
      (tester) async {
        await onIos(() async {
          final done = Completer<void>();
          await tester.pumpWidget(
            host(() => done.future, disableAnimations: true),
          );
          final g = await finger(tester);
          await pullTo(tester, g, threshold + 5);
          expect(
            tester.widget<AnimatedRotation>(arrow).duration,
            Duration.zero,
          );
          await tester.pump(const Duration(milliseconds: 16));
          expect(turnsOfArrow(tester), 0.5);
          await g.up();
          await frames(tester, 30);
          expect(loader, findsOneWidget);
          done.complete();
          await tester.pump();
          expect(circle, findsNothing, reason: 'без гашения, сразу');
        });
      },
    );
  });

  group('iOS (с отскоком): жест не от начала и повторные жесты', () {
    testWidgets(
      'в одном жесте: сначала вниз по списку, потом назад и за начало: кружок виден, только пока список за началом, обновление по тому же порогу',
      (tester) async {
        await onIos(() async {
          var calls = 0;
          final done = Completer<void>();
          await tester.pumpWidget(
            host(() {
              calls++;
              return done.future;
            }, rows: 30),
          );
          final g = await finger(tester);
          for (var i = 0; i < 40; i++) {
            await g.moveBy(const Offset(0, -6));
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(pulled(tester), lessThan(0), reason: 'список прокручен вниз');
          expect(circle, findsNothing);
          var seenCircle = false;
          for (var i = 0; i < 200 && pulled(tester) < threshold + 10; i++) {
            await g.moveBy(const Offset(0, 6));
            await tester.pump(const Duration(milliseconds: 16));
            if (pulled(tester) < -1) {
              expect(circle, findsNothing, reason: 'список ещё не у начала');
            }
            if (pulled(tester) > 1) {
              expect(circle, findsOneWidget, reason: 'список за началом');
              seenCircle = true;
            }
          }
          expect(seenCircle, isTrue);
          expect(pulled(tester), greaterThanOrEqualTo(threshold + 10));
          await tester.pump(const Duration(milliseconds: 200));
          expect(turnsOfArrow(tester), 0.5);
          await g.up();
          await frames(tester, 60);
          expect(calls, 1);
          expect(loader, findsOneWidget);
          done.complete();
          await tester.pumpAndSettle();
        });
      },
    );

    testWidgets(
      'жест начат не у начала списка (список уже прокручен): тянем вниз за начало — кружка и обновления нет, как у RefreshIndicator',
      (tester) async {
        await onIos(() async {
          var calls = 0;
          await tester.pumpWidget(
            host(() async {
              calls++;
            }, rows: 30),
          );
          tester
              .state<ScrollableState>(find.byType(Scrollable).first)
              .position
              .jumpTo(200);
          await tester.pump();
          final g = await finger(tester);
          for (var i = 0; i < 120; i++) {
            await g.moveBy(const Offset(0, 8));
            await tester.pump(const Duration(milliseconds: 16));
            expect(circle, findsNothing, reason: 'шаг $i');
          }
          expect(pulled(tester), greaterThan(threshold + 10));
          await g.up();
          await frames(tester, 200);
          expect(calls, 0);
          expect(circle, findsNothing);
        });
      },
    );

    testWidgets(
      'пока идёт обновление, новое касание списка кружок и обновление не трогает',
      (tester) async {
        await onIos(() async {
          final done = Completer<void>();
          var calls = 0;
          await tester.pumpWidget(
            host(() {
              calls++;
              return done.future;
            }),
          );
          final g = await finger(tester);
          await pullTo(tester, g, threshold + 10);
          await g.up();
          await frames(tester, 40);
          expect(loader, findsOneWidget);
          final g2 = await finger(tester);
          await pullTo(tester, g2, threshold + 10);
          expect(loader, findsOneWidget);
          expect(arrow, findsNothing);
          await g2.up();
          await frames(tester, 80);
          expect(loader, findsOneWidget);
          expect(calls, 1);
          done.complete();
          await tester.pumpAndSettle();
          expect(circle, findsNothing);
        });
      },
    );

    testWidgets(
      'после жеста до порога ход не висит: позднее смещение списка само кружок не показывает',
      (tester) async {
        await onIos(() async {
          await tester.pumpWidget(host(() async {}));
          final g = await finger(tester);
          await pullTo(tester, g, threshold - 40);
          await g.up();
          await tester.pumpAndSettle();
          expect(circle, findsNothing);
          tester
              .state<ScrollableState>(find.byType(Scrollable).first)
              .position
              .jumpTo(-30);
          await tester.pump();
          expect(circle, findsNothing);
          await tester.pumpAndSettle();
        });
      },
    );

    testWidgets(
      'порог берётся от высоты окна списка: в окне 1200 pt он 200 pt, а не 100',
      (tester) async {
        await onIos(() async {
          tester.view.physicalSize = const Size(400, 1200);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          var calls = 0;
          await tester.pumpWidget(
            host(() async {
              calls++;
            }),
          );
          final g = await finger(tester);
          await pullTo(tester, g, 150);
          await tester.pump(const Duration(milliseconds: 200));
          expect(turnsOfArrow(tester), 0, reason: '150 меньше порога 200');
          await pullTo(tester, g, 205);
          await tester.pump(const Duration(milliseconds: 200));
          expect(turnsOfArrow(tester), 0.5);
          await g.up();
          await frames(tester, 60);
          expect(calls, 1);
          await tester.pumpAndSettle();
        });
      },
    );
  });

  group('VoiceOver и вызов без жеста', () {
    /// Узел семантики с действием «Обновить» и идентификатор действия.
    (SemanticsNode, int)? actionNode(WidgetTester tester) {
      (SemanticsNode, int)? found;
      void visit(SemanticsNode n) {
        final ids = n.getSemanticsData().customSemanticsActionIds;
        if (ids != null) {
          for (final id in ids) {
            if (CustomSemanticsAction.getAction(id)?.label ==
                pullRefreshActionLabel) {
              found = (n, id);
            }
          }
        }
        n.visitChildren((c) {
          visit(c);
          return true;
        });
      }

      visit(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
      return found;
    }

    testWidgets(
      'у списка действие «Обновить»: оно запускает обновление, пока идёт — кружок с одной подписью «Обновление»',
      (tester) async {
        final handle = tester.ensureSemantics();
        final done = Completer<void>();
        var calls = 0;
        await tester.pumpWidget(
          host(() {
            calls++;
            return done.future;
          }),
        );
        final node = actionNode(tester);
        expect(node, isNotNull, reason: 'действие «Обновить» должно быть');
        expect(find.bySemanticsLabel(pullRefreshLabel), findsNothing);
        tester.binding.pipelineOwner.semanticsOwner!.performAction(
          node!.$1.id,
          SemanticsAction.customAction,
          node.$2,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(calls, 1);
        expect(loader, findsOneWidget);
        expect(find.bySemanticsLabel(pullRefreshLabel), findsOneWidget);
        // повторное действие, пока идёт обновление, второго запроса не делает
        final again = actionNode(tester);
        tester.binding.pipelineOwner.semanticsOwner!.performAction(
          again!.$1.id,
          SemanticsAction.customAction,
          again.$2,
        );
        await tester.pump();
        expect(calls, 1);
        done.complete();
        await tester.pumpAndSettle();
        expect(circle, findsNothing);
        handle.dispose();
      },
    );

    testWidgets(
      'пока тянем, кружок вне семантики: подписи «Обновление» и «Загрузка» нет',
      (tester) async {
        await onIos(() async {
          final handle = tester.ensureSemantics();
          await tester.pumpWidget(host(() async {}));
          final g = await finger(tester);
          await pullTo(tester, g, threshold + 5);
          await tester.pump(const Duration(milliseconds: 200));
          expect(circle, findsOneWidget);
          expect(find.bySemanticsLabel(pullRefreshLabel), findsNothing);
          expect(find.bySemanticsLabel(moneyLoaderLabel), findsNothing);
          await g.up();
          await tester.pumpAndSettle();
          handle.dispose();
        });
      },
    );

    testWidgets(
      'программный show() RefreshIndicator обновляет, как раньше (без жеста пропуска нет)',
      (tester) async {
        var calls = 0;
        await tester.pumpWidget(
          host(() async {
            calls++;
          }),
        );
        unawaited(
          tester
              .state<RefreshIndicatorState>(find.byType(RefreshIndicator))
              .show(),
        );
        await tester.pumpAndSettle();
        expect(calls, 1);
      },
    );
  });

  group('Android (жёсткие края): штатное вытягивание тоже работает', () {
    testWidgets(
      'вытянули: пока идёт обновление, сверху по центру кружок с индикатором 32 pt; ответ пришёл — исчез',
      (tester) async {
        final done = Completer<void>();
        var calls = 0;
        await tester.pumpWidget(
          host(() {
            calls++;
            return done.future;
          }),
        );
        await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(calls, 1);
        expect(circle, findsOneWidget);
        expect(loader, findsOneWidget);
        expect(tester.getSize(loader), const Size.square(moneyLoaderSizePull));
        expect(tester.getSize(circle), const Size.square(48));
        final screen = tester.getRect(find.byType(Scaffold));
        expect(tester.getCenter(circle).dx, closeTo(screen.center.dx, 0.5));
        expect(tester.getTopLeft(circle).dy, closeTo(screen.top + 8, 0.5));
        done.complete();
        await tester.pumpAndSettle();
        expect(circle, findsNothing);
        expect(find.byType(MoneyLoader), findsNothing);
      },
    );

    testWidgets('кружок не перехватывает касания: над ним IgnorePointer', (
      tester,
    ) async {
      final done = Completer<void>();
      await tester.pumpWidget(host(() => done.future));
      await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(circle, findsOneWidget);
      expect(
        find.ancestor(
          of: circle,
          matching: find.byWidgetPredicate(
            (w) => w is IgnorePointer && w.ignoring,
          ),
        ),
        findsWidgets,
      );
      done.complete();
      await tester.pumpAndSettle();
      expect(circle, findsNothing);
    });

    testWidgets(
      'без вытягивания кружка нет, обычная прокрутка обновление не запускает',
      (tester) async {
        var calls = 0;
        await tester.pumpWidget(host(() async => calls++));
        await tester.fling(find.byType(ListView), const Offset(0, -200), 1000);
        await tester.pumpAndSettle();
        expect(calls, 0);
        expect(circle, findsNothing);
      },
    );

    testWidgets(
      'крупный шрифт: индикатор в кружке не больше 40 pt, кружок 48',
      (tester) async {
        final done = Completer<void>();
        await tester.pumpWidget(host(() => done.future, scale: 3.1176));
        await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(tester.getSize(loader).width, moneyLoaderMaxPull);
        expect(tester.getSize(circle), const Size.square(48));
        done.complete();
        await tester.pumpAndSettle();
      },
    );
  });
}
