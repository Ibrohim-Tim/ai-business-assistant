import 'dart:async';

import 'package:app/app/button_label.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/more/ui/logout_dialog.dart';
import 'package:app/features/more/ui/more_screen.dart';
import 'package:flutter/material.dart';

import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/roboto.dart';
import '../../../support/scroll_checks.dart';
import '../../../support/word_checks.dart';
import 'more_screen_test.dart' show pumpMore;

// Подтверждение выхода: «Отмена» не выходит, «Выйти» выходит ровно один раз, закрытие вне диалога и «назад» = «Отмена».

Finder get row => find.byKey(const Key('logout'));
Finder get dialog => find.byKey(const Key('logout-dialog'));
Finder get cancel => find.byKey(const Key('logout-cancel'));
Finder get confirm => find.byKey(const Key('logout-confirm'));

Future<void> openDialog(WidgetTester tester) async {
  await tester.tap(row);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadRoboto);

  group('текст и состав', () {
    testWidgets('заголовок, пояснение и две кнопки', (tester) async {
      await pumpMore(tester);
      await openDialog(tester);
      expect(dialog, findsOneWidget);
      expect(find.text('Выйти из аккаунта?'), findsOneWidget);
      expect(
        find.text('Чтобы войти снова, понадобится новый код активации.'),
        findsOneWidget,
      );
      expect(
        find.descendant(of: cancel, matching: find.text('Отмена')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: confirm, matching: find.text('Выйти')),
        findsOneWidget,
      );
    });

    testWidgets('сам по себе тап по «Выйти» на экране ничего не отправляет', (
      tester,
    ) async {
      final s = await pumpMore(tester);
      await openDialog(tester);
      verifyNever(() => s.fixture.api.logout());
      verifyNever(() => s.fixture.tokens.delete());
    });

    test('пояснение правдиво: код одноразовый, повторный ввод невозможен (текст закреплён)', () {
      expect(
        logoutDialogText,
        'Чтобы войти снова, понадобится новый код активации.',
      );
      expect(logoutDialogTitle, 'Выйти из аккаунта?');
      expect(logoutCancelLabel, 'Отмена');
      expect(logoutConfirmLabel, 'Выйти');
    });
  });

  group('«Отмена» и закрытие вне диалога', () {
    testWidgets(
      '«Отмена»: диалог закрыт, выхода не было, экран «Ещё» на месте',
      (tester) async {
        final s = await pumpMore(tester);
        await openDialog(tester);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(find.byType(MoreScreen), findsOneWidget);
        expect(find.text('ООО Ромашка'), findsOneWidget);
        verifyNever(() => s.fixture.api.logout());
        verifyNever(() => s.fixture.tokens.delete());
      },
    );

    testWidgets('тап вне диалога равен «Отмене»: диалог закрыт, выхода нет', (
      tester,
    ) async {
      final s = await pumpMore(tester);
      await openDialog(tester);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing, reason: 'диалог закрылся');
      expect(find.byType(MoreScreen), findsOneWidget);
      verifyNever(() => s.fixture.api.logout());
      verifyNever(() => s.fixture.tokens.delete());
    });

    testWidgets('системное «назад» равно «Отмене»', (tester) async {
      final s = await pumpMore(tester);
      await openDialog(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(dialog, findsNothing, reason: 'диалог закрылся');
      expect(find.byType(MoreScreen), findsOneWidget);
      verifyNever(() => s.fixture.api.logout());
      verifyNever(() => s.fixture.tokens.delete());
    });

    testWidgets('после «Отмены» можно открыть диалог снова и выйти', (
      tester,
    ) async {
      final s = await pumpMore(tester);
      await openDialog(tester);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      await openDialog(tester);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      verify(() => s.fixture.api.logout()).called(1);
    });
  });

  group('«Выйти» в диалоге', () {
    testWidgets(
      'выход выполняется ровно один раз: сервер уведомлён, токен стёрт',
      (tester) async {
        final s = await pumpMore(tester);
        await openDialog(tester);
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        verify(() => s.fixture.api.logout()).called(1);
        verify(() => s.fixture.tokens.delete()).called(1);
      },
    );

    testWidgets(
      'двойное нажатие «Выйти»: экран под диалогом остаётся (второй pop его не убирает)',
      (tester) async {
        // «Ещё» открыта поверх другого экрана: лишний pop убрал бы именно «Ещё» и показал бы нижний экран
        final f = AuthFixture();
        final release = Completer<void>();
        when(() => f.api.logout()).thenAnswer((_) => release.future);
        when(() => f.api.me()).thenAnswer((_) async => testProfile);
        final auth = f.cubit();
        addTearDown(auth.close);
        await auth.startUnlocked();
        tester.view.physicalSize = const Size(402, 874);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          BlocProvider<AuthCubit>.value(
            value: auth,
            child: MaterialApp(
              theme: buildAppTheme(),
              home: Builder(
                builder: (context) => GestureDetector(
                  key: const Key('open-more'),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => const MoreScreen()),
                  ),
                  child: const Scaffold(
                    body: Center(child: Text('корневой экран')),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('open-more')));
        await tester.pumpAndSettle();
        await openDialog(tester);
        // обработчик «Выйти» вызывается дважды подряд до кадра закрытия (двойная активация, например от VoiceOver)
        final onPressed = tester.widget<TextButton>(confirm).onPressed!;
        onPressed();
        onPressed();
        await tester.pumpAndSettle();
        expect(
          find.byType(MoreScreen),
          findsOneWidget,
          reason: 'экран «Ещё» не убран вторым pop',
        );
        expect(find.text('корневой экран'), findsNothing);
        release.complete();
        await tester.pumpAndSettle();
        verify(() => f.api.logout()).called(1);
      },
    );

    testWidgets(
      'двойное нажатие «Выйти» не дублирует выход и не закрывает экран под диалогом',
      (tester) async {
        final f = AuthFixture();
        final release = Completer<void>();
        when(() => f.api.logout()).thenAnswer((_) => release.future);
        await pumpMore(tester, fixture: f);
        await openDialog(tester);
        // два нажатия подряд, до первого кадра закрытия
        final onPressed = tester.widget<TextButton>(confirm).onPressed!;
        onPressed();
        onPressed();
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(
          find.byType(MoreScreen),
          findsOneWidget,
          reason: 'второй pop не убрал экран под диалогом',
        );
        expect(tester.takeException(), isNull);
        release.complete();
        await tester.pumpAndSettle();
        verify(() => f.api.logout()).called(1);
      },
    );

    testWidgets(
      'второе нажатие на строку «Выйти», пока диалог открывается, второй диалог не открывает',
      (tester) async {
        await pumpMore(tester);
        // обработчик строки вызывается дважды подряд до первого кадра (двойной тап быстрее появления подложки диалога)
        final onTap = tester
            .widget<InkWell>(
              find.descendant(of: row, matching: find.byType(InkWell)),
            )
            .onTap!;
        onTap();
        onTap();
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        // и один «Отмена» закрывает диалог целиком: под ним нет второго
        await tester.tap(cancel);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
      },
    );

    testWidgets('пока выход идёт, в строке индикатор и второго выхода нет', (
      tester,
    ) async {
      final f = AuthFixture();
      final release = Completer<void>();
      when(() => f.api.logout()).thenAnswer((_) => release.future);
      await pumpMore(tester, fixture: f);
      await openDialog(tester);
      await tester.tap(confirm);
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.descendant(
          of: row,
          matching: find.byIcon(Icons.chevron_right_rounded),
        ),
        findsNothing,
      );
      final handle = tester.ensureSemantics();
      expect(
        tester.getSemantics(row).getSemanticsData().flagsCollection.isEnabled,
        Tristate.isFalse,
        reason: 'пока выход идёт, строка неактивна',
      );
      handle.dispose();
      expect(
        tester
            .widget<InkWell>(
              find.descendant(of: row, matching: find.byType(InkWell)),
            )
            .onTap,
        isNull,
      );
      await tester.tap(row, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 500));
      expect(dialog, findsNothing, reason: 'диалог повторно не открылся');
      release.complete();
      await tester.pumpAndSettle();
      verify(() => f.api.logout()).called(1);
    });
  });

  group('кнопки', () {
    testWidgets('«Отмена» по умолчанию: на ней фокус, не на «Выйти»', (
      tester,
    ) async {
      await pumpMore(tester);
      await openDialog(tester);
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(focused, isNotNull, reason: 'фокус где-то есть');
      final owner = focused!.findAncestorWidgetOfExactType<TextButton>();
      expect(owner?.key, const Key('logout-cancel'));
    });

    for (final scale in [1.0, 2.0, 3.1176]) {
      for (final width in [360.0, 402.0]) {
        testWidgets(
          'ширина $width, масштаб $scale: кнопки не меньше 48 pt, подписи через ButtonLabel, ничего не рвётся',
          (tester) async {
            await pumpMore(tester, size: Size(width, 874), textScale: scale);
            await openDialog(tester);
            expect(tester.takeException(), isNull);
            for (final button in [cancel, confirm]) {
              final size = tester.getSize(button);
              expect(size.height, greaterThanOrEqualTo(48));
              expect(size.width, greaterThanOrEqualTo(48));
              // сама кнопка (подложка нажатия), а не только запас вокруг неё: не ниже 48
              final surface = tester.getSize(
                find
                    .descendant(of: button, matching: find.byType(InkWell))
                    .first,
              );
              expect(surface.height, greaterThanOrEqualTo(48));
              expect(
                (tester.widget(button) as ButtonStyleButton).child,
                isA<ButtonLabel>(),
              );
            }
            expectNothingClipped(tester, width);
            expect(wordsThatDoNotFit(tester), isEmpty);
            expect(brokenWords(tester), isEmpty);
            // диалог целиком в экране
            final rect = tester.getRect(find.byType(AlertDialog));
            expect(rect.left, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(width + 0.5));
          },
        );
      }
    }

    testWidgets(
      '«Выйти» отличается цветом предупреждения, «Отмена» — цветом акцента; смысл несёт и подпись',
      (tester) async {
        await pumpMore(tester);
        await openDialog(tester);
        Color? color(Finder button) {
          final style = (tester.widget(button) as ButtonStyleButton).style!;
          return style.foregroundColor!.resolve({});
        }

        expect(color(confirm), AppColors.error);
        expect(color(cancel), AppColors.accent);
        expect(color(confirm), isNot(color(cancel)));
        expect(find.text('Выйти'), findsNWidgets(2)); // строка и кнопка
      },
    );

    testWidgets(
      'заголовок, как все заголовки приложения, растёт не дальше предела 2,0; пояснение и кнопки предела не имеют',
      (tester) async {
        await pumpMore(tester, textScale: 3.1176);
        await openDialog(tester);
        double scaleOf(String text) {
          final paragraph =
              find
                      .descendant(
                        of: find.text(text),
                        matching: find.byType(RichText),
                      )
                      .evaluate()
                      .first
                      .renderObject!
                  as RenderParagraph;
          return paragraph.textScaler.scale(10) / 10;
        }

        expect(scaleOf(logoutDialogTitle), closeTo(2.0, 0.01));
        expect(scaleOf(logoutDialogText), closeTo(3.1176, 0.01));
      },
    );

    testWidgets('фон диалога задан явно, без подкраски Material 3', (
      tester,
    ) async {
      await pumpMore(tester);
      await openDialog(tester);
      final alert = tester.widget<AlertDialog>(find.byType(AlertDialog));
      expect(alert.backgroundColor, AppPalette.light.card);
      // подкраску Material 3 отключает тема диалогов: сам диалог её не задаёт, а тема даёт прозрачный цвет
      expect(
        Theme.of(tester.element(find.byType(AlertDialog)))
            .dialogTheme
            .surfaceTintColor,
        Colors.transparent,
      );
    });
  });

  group('VoiceOver (iOS)', () {
    testWidgets(
      'диалог объявляется как диалог; заголовок первый; кнопки доступны; экран под ним скрыт',
      (tester) async {
        await onIos(() async {
          final handle = tester.ensureSemantics();
          await pumpMore(tester);
          await openDialog(tester);

          // роль диалога у узла AlertDialog, а область маршрута (scopesRoute) выше него: остальное приложение не читается
          final node = tester.getSemantics(dialog);
          expect(node.getSemanticsData().role, SemanticsRole.alertDialog);
          var scoped = false;
          for (SemanticsNode? n = node; n != null; n = n.parent) {
            if (n.getSemanticsData().flagsCollection.scopesRoute) scoped = true;
          }
          expect(scoped, isTrue, reason: 'диалог — своя область маршрута');

          // порядок обхода внутри диалога: заголовок, пояснение, «Отмена», «Выйти»
          final order = <String>[];
          void visit(SemanticsNode n) {
            if (n.label.isNotEmpty) order.add(n.label);
            n.visitChildren((c) {
              visit(c);
              return true;
            });
          }

          visit(node);
          expect(order, [
            logoutDialogTitle,
            logoutDialogText,
            logoutCancelLabel,
            logoutConfirmLabel,
          ]);

          final title = tester.getSemantics(find.text(logoutDialogTitle));
          expect(title.getSemanticsData().flagsCollection.isHeader, isTrue);
          for (final button in [cancel, confirm]) {
            final flags = tester
                .getSemantics(button)
                .getSemanticsData()
                .flagsCollection;
            expect(flags.isButton, isTrue);
            expect(flags.isEnabled, Tristate.isTrue);
          }

          // экран «Ещё» под диалогом не читается: от корня дерева семантики достижимы только диалог и подложка «закрыть»
          final reachable = <String>[];
          void walk(SemanticsNode n) {
            if (n.label.isNotEmpty) reachable.add(n.label);
            n.visitChildren((c) {
              walk(c);
              return true;
            });
          }

          var root = node;
          while (root.parent != null) {
            root = root.parent!;
          }
          walk(root);
          expect(reachable.where((l) => l == logoutConfirmLabel), hasLength(1));
          expect(reachable, isNot(contains('ООО Ромашка')));
          expect(reachable, containsAll([logoutDialogTitle, logoutDialogText]));
          handle.dispose();
        });
      },
    );

    testWidgets('закрытие вне диалога доступно и для VoiceOver', (
      tester,
    ) async {
      await onIos(() async {
        final handle = tester.ensureSemantics();
        await pumpMore(tester);
        await openDialog(tester);
        expect(find.bySemanticsLabel('Dismiss'), findsOneWidget);
        handle.dispose();
      });
    });
  });
}
