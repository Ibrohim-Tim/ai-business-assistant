import 'package:app/app/theme.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/ui/auth_messages.dart';
import 'package:app/features/auth/ui/code_screen.dart';
import 'package:app/features/auth/ui/lock_screen.dart';
import 'package:app/features/auth/ui/retry_screen.dart';
import 'package:app/features/auth/ui/state_view.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../features/auth/ui/code_screen_test.dart'
    show pumpScreen, submitValidCode;
import '../support/auth_fixture.dart';
import '../support/layout_checks.dart';

// Экраны входа и состояния без доступа в теме макета: раскладка на ширинах 320/375/402 и масштабах 1.0/2.0/3.0/максимум
// (наибольший размер Dynamic Type на iOS, AX5), ничего не обрезается, кнопки не меньше 44 pt, доступность по меткам.

class MockAuthCubit extends MockCubit<AuthState> implements AuthCubit {}

const List<double> widths = [320, 375, 402];
const double maxIosScale = 3.1176;
const List<double> scales = [1.0, 2.0, 3.0, maxIosScale];

Future<MockAuthCubit> pumpState(
  WidgetTester tester,
  AuthState state,
  Widget screen, {
  required double width,
  required double scale,
  double height = 844,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final cubit = MockAuthCubit();
  whenListen(cubit, const Stream<AuthState>.empty(), initialState: state);
  when(cubit.unlock).thenAnswer((_) async {});
  when(cubit.retry).thenAnswer((_) async {});
  await tester.pumpWidget(
    BlocProvider<AuthCubit>.value(
      value: cubit,
      child: MaterialApp(theme: buildAppTheme(), home: screen),
    ),
  );
  await tester.pump();
  return cubit;
}

/// Всё, что нарисовано, помещается: ни исключений, ни обрезки, ни выхода за экран; кнопка не меньше 44 pt и видна
/// после прокрутки (экраны прокручиваются).
Future<void> expectFitsAndTappable(
  WidgetTester tester,
  double width, {
  Finder? button,
}) async {
  expect(tester.takeException(), isNull);
  expectNothingClipped(tester, width);
  for (final element in find.byType(Text).evaluate()) {
    final text = (element.widget as Text).data;
    if (text == null) continue;
    expectParagraphFits(text);
  }
  if (button != null && button.evaluate().isNotEmpty) {
    final size = tester.getSize(button);
    expect(size.height, greaterThanOrEqualTo(44), reason: 'область нажатия');
    expect(size.width, greaterThanOrEqualTo(44), reason: 'область нажатия');
    await tester.ensureVisible(button);
    await tester.pump();
    final rect = tester.getRect(button);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(width + 0.5));
  }
}

void main() {
  group('блокировка: раскладка', () {
    final states = <String, AuthLocked>{
      'обычная': const AuthLocked(),
      'нет ни Face ID, ни код-пароля': const AuthLocked(unavailable: true),
      'идёт проверка': const AuthLocked(busy: true),
    };
    for (final width in widths) {
      for (final scale in scales) {
        states.forEach((name, state) {
          testWidgets('$name, ширина $width, масштаб $scale', (tester) async {
            await pumpState(
              tester,
              state,
              const LockScreen(),
              width: width,
              scale: scale,
              height: 640,
            );
            await expectFitsAndTappable(
              tester,
              width,
              button: find.widgetWithText(FilledButton, 'Повторить'),
            );
            expect(find.text('Приложение заблокировано'), findsOneWidget);
            expect(
              find.text('На телефоне недоступны ни Face ID, ни код-пароль.'),
              state.unavailable ? findsOneWidget : findsNothing,
            );
            expect(
              find.byType(CircularProgressIndicator),
              state.busy ? findsOneWidget : findsNothing,
            );
          });
        });
      }
    }
  });

  group('нет связи: раскладка', () {
    for (final width in widths) {
      for (final scale in scales) {
        for (final reason in UnavailableReason.values) {
          testWidgets('${reason.name}, ширина $width, масштаб $scale', (
            tester,
          ) async {
            await pumpState(
              tester,
              AuthUnavailable(reason),
              const RetryScreen(),
              width: width,
              scale: scale,
              height: 640,
            );
            await expectFitsAndTappable(
              tester,
              width,
              button: find.widgetWithText(FilledButton, 'Повторить'),
            );
            expect(find.text(unavailableText(reason)), findsOneWidget);
          });
        }
      }
    }
  });

  group('кнопки действуют как раньше', () {
    testWidgets('«Повторить» на блокировке вызывает unlock', (tester) async {
      final cubit = await pumpState(
        tester,
        const AuthLocked(),
        const LockScreen(),
        width: 390,
        scale: 1,
      );
      await tester.tap(find.text('Повторить'));
      verify(cubit.unlock).called(1);
    });

    testWidgets('«Повторить» без связи вызывает retry', (tester) async {
      final cubit = await pumpState(
        tester,
        const AuthUnavailable(UnavailableReason.network),
        const RetryScreen(),
        width: 390,
        scale: 1,
      );
      await tester.tap(find.text('Повторить'));
      verify(cubit.retry).called(1);
    });
  });

  group('вид по макету', () {
    testWidgets('кнопка 52 pt и радиус 14, значок в круге 72', (tester) async {
      await pumpState(
        tester,
        const AuthLocked(),
        const LockScreen(),
        width: 390,
        scale: 1,
      );
      expect(tester.getSize(find.byType(FilledButton)).height, 52);
      final circle = find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration! as BoxDecoration).shape == BoxShape.circle,
      );
      expect(tester.getSize(circle), const Size(72, 72));
      expect(
        (tester.widget<Container>(circle).decoration! as BoxDecoration).color,
        AppColors.accentTint,
      );
      final title = tester.widget<Text>(find.text('Приложение заблокировано'));
      expect(title.style!.fontSize, 24);
      expect(title.style!.fontWeight, FontWeight.w700);
    });

    testWidgets(
      'значок «нет связи» нейтральный (плашка), блокировки — акцентный',
      (tester) async {
        await pumpState(
          tester,
          const AuthUnavailable(UnavailableReason.network),
          const RetryScreen(),
          width: 390,
          scale: 1,
        );
        final circle = find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).shape == BoxShape.circle,
        );
        expect(
          (tester.widget<Container>(circle).decoration! as BoxDecoration).color,
          AppColors.note,
        );
        // Заголовка «Нет связи» в приложении нет: сообщение набрано заголовочным стилем 20 жирным по центру.
        final message = tester.widget<Text>(
          find.text(unavailableText(UnavailableReason.network)),
        );
        expect(message.style!.fontSize, 20);
        expect(message.style!.fontWeight, FontWeight.w700);
        expect(message.textAlign, TextAlign.center);
        final icon = tester.widget<Icon>(find.byIcon(Icons.wifi_off_rounded));
        expect(icon.color, AppColors.noteText);
      },
    );
  });

  group('экран кода: вид по макету', () {
    testWidgets('поле высотой 56, кнопка 52, значок 56, заголовок 26 жирным', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpScreen(tester, AuthFixture(stored: null));
      expect(tester.getSize(find.byType(TextField)).height, closeTo(56, 1));
      expect(tester.getSize(find.byType(FilledButton)).height, 52);
      expect(tester.getSize(find.byType(AppLogoTile)), const Size(56, 56));
      // значок слева на поле экрана, как заголовок
      expect(tester.getTopLeft(find.byType(AppLogoTile)).dx, 16);
      final title = tester.widget<Text>(find.text('Введите код активации'));
      expect(title.style!.fontSize, 26);
      expect(title.style!.fontWeight, FontWeight.w700);
      // заголовок слева, не по центру
      expect(tester.getTopLeft(find.text('Введите код активации')).dx, 16);
      // без ошибки рамка поля обычная
      final decoration = tester
          .widget<TextField>(find.byType(TextField))
          .decoration!;
      expect(decoration.enabledBorder, isNull);
      expect(decoration.focusedBorder, isNull);
    });

    testWidgets('пояснение после выхода показано акцентным цветом слева', (
      tester,
    ) async {
      final f = AuthFixture();
      final cubit = f.cubit();
      addTearDown(cubit.close);
      await cubit.start();
      cubit.sessionExpired();
      await tester.pumpWidget(
        BlocProvider<AuthCubit>.value(
          value: cubit,
          child: MaterialApp(theme: buildAppTheme(), home: const CodeScreen()),
        ),
      );
      await tester.pump();
      final notice = tester.widget<Text>(
        find.text('Сессия закончилась, введите новый код'),
      );
      expect(notice.style!.color, AppColors.accent);
      expect(notice.textAlign, isNull);
    });
  });

  group('экран кода: ошибка и пояснение при любом масштабе', () {
    for (final width in widths) {
      for (final scale in scales) {
        testWidgets('ошибка под полем, ширина $width, масштаб $scale', (
          tester,
        ) async {
          // Высокий экран: экран кода прокручивается, а проверяется весь текст, а не видимая часть.
          tester.view.physicalSize = Size(width, 4000);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          final f = AuthFixture(stored: null);
          when(
            () => f.api.activate(
              code: any(named: 'code'),
              deviceLabel: any(named: 'deviceLabel'),
            ),
          ).thenAnswer((_) async => throw const ApiUnauthorized());
          await pumpScreen(tester, f);
          await submitValidCode(tester);

          expect(
            find.text(
              'Код не подошёл. Проверьте код или запросите новый у поддержки',
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          expectNothingClipped(tester, width, skipLimits: {'XXXX-XXXX-XXXX'});
          expectParagraphFits(
            'Код не подошёл. Проверьте код или запросите новый у поддержки',
          );
          // У текста ошибки значок-предупреждение того же цвета: ошибка читается не только цветом.
          final errorIcon = tester.widget<Icon>(
            find.byIcon(Icons.warning_amber_rounded),
          );
          expect(errorIcon.color, AppColors.error);
          expect(
            tester
                .widget<Text>(find.textContaining('Код не подошёл'))
                .style!
                .color,
            AppColors.error,
          );
          // Поле очищено, кнопка неактивна, красная рамка у поля.
          expect(
            tester.widget<TextField>(find.byType(TextField)).controller!.text,
            isEmpty,
          );
          expect(
            tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
            isNull,
          );
          final decoration = tester
              .widget<TextField>(find.byType(TextField))
              .decoration!;
          expect(
            (decoration.enabledBorder! as OutlineInputBorder).borderSide.color,
            AppColors.error,
          );
          // Красная рамка толще обычной (2 против 1,5): ошибка видна и без цвета.
          expect(
            (decoration.enabledBorder! as OutlineInputBorder).borderSide.width,
            2,
          );
          expect(
            (decoration.focusedBorder! as OutlineInputBorder).borderSide.width,
            2,
          );
          // Подсказка в поле по-прежнему в одну строку без многоточия.
          expectOneLineNotTruncated('XXXX-XXXX-XXXX');
          final hint =
              find
                      .descendant(
                        of: find.text('XXXX-XXXX-XXXX'),
                        matching: find.byType(RichText),
                      )
                      .evaluate()
                      .first
                      .renderObject!
                  as RenderParagraph;
          expect(hint.didExceedMaxLines, isFalse);
        });
      }
    }
  });

  group('доступность', () {
    for (final scale in const [1.0, 2.0]) {
      testWidgets(
        'блокировка: метки, области нажатия, контраст, масштаб $scale',
        (tester) async {
          final handle = tester.ensureSemantics();
          await pumpState(
            tester,
            const AuthLocked(unavailable: true),
            const LockScreen(),
            width: 390,
            scale: scale,
          );
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          handle.dispose();
        },
      );

      testWidgets(
        'нет связи: метки, области нажатия, контраст, масштаб $scale',
        (tester) async {
          final handle = tester.ensureSemantics();
          await pumpState(
            tester,
            const AuthUnavailable(UnavailableReason.network),
            const RetryScreen(),
            width: 390,
            scale: scale,
          );
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          handle.dispose();
        },
      );

      testWidgets(
        'экран кода: метки, области нажатия, контраст, масштаб $scale',
        (tester) async {
          final handle = tester.ensureSemantics();
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          await pumpScreen(tester, AuthFixture(stored: null));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          handle.dispose();
        },
      );
    }

    testWidgets(
      'значок и плитка приложения украшение: в дереве семантики их нет, заголовки помечены',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpState(
          tester,
          const AuthLocked(),
          const LockScreen(),
          width: 390,
          scale: 1,
        );
        expect(
          tester.getSemantics(find.text('Приложение заблокировано')),
          matchesSemantics(
            label: 'Приложение заблокировано',
            isHeader: true,
            textDirection: TextDirection.ltr,
          ),
        );
        expect(find.bySemanticsLabel(RegExp('lock|Lock')), findsNothing);
        handle.dispose();

        final handle2 = tester.ensureSemantics();
        await pumpScreen(tester, AuthFixture(stored: null));
        expect(
          tester.getSemantics(find.text('Введите код активации')),
          matchesSemantics(
            label: 'Введите код активации',
            isHeader: true,
            textDirection: TextDirection.ltr,
          ),
        );
        handle2.dispose();
      },
    );

    testWidgets('ошибка под полем озвучивается сама (liveRegion)', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final f = AuthFixture(stored: null);
      when(
        () => f.api.activate(
          code: any(named: 'code'),
          deviceLabel: any(named: 'deviceLabel'),
        ),
      ).thenAnswer((_) async => throw const ApiUnauthorized());
      await pumpScreen(tester, f);
      await submitValidCode(tester);
      final node = tester.getSemantics(find.textContaining('Код не подошёл'));
      expect(node.flagsCollection.isLiveRegion, isTrue);
      handle.dispose();
    });
  });
}
