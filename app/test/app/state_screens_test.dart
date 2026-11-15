import 'package:app/app/money_loader.dart';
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
import '../support/roboto.dart';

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
  setUpAll(loadRoboto);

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
              find.byType(MoneyLoader),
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

  group('главная кнопка закреплена внизу, текст прокручивается над ней', () {
    final cases = <String, (AuthState, Widget)>{
      'блокировка': (const AuthLocked(unavailable: true), const LockScreen()),
      'нет связи': (
        const AuthUnavailable(UnavailableReason.storage),
        const RetryScreen(),
      ),
    };
    cases.forEach((name, spec) {
      for (final size in const [Size(320, 568), Size(402, 874)]) {
        for (final scale in const [1.0, 2.0, maxIosScale]) {
          testWidgets(
            '$name, ${size.width.toInt()}×${size.height.toInt()}, масштаб $scale: кнопка на виду без прокрутки',
            (tester) async {
              await pumpState(
                tester,
                spec.$1,
                spec.$2,
                width: size.width,
                scale: scale,
                height: size.height,
              );
              expect(tester.takeException(), isNull);
              final button = tester.getRect(find.byType(FilledButton));
              // кнопка целиком в видимой области и на 16 pt выше нижнего края (поле экрана)
              expect(
                button.bottom,
                size.height - 16,
                reason: 'кнопка закреплена внизу с полем 16',
              );
              expect(button.left, 16);
              expect(button.right, size.width - 16);
              expect(button.height, greaterThanOrEqualTo(52));
            },
          );
        }
      }

      testWidgets('$name: текст прокручивается, кнопка остаётся на месте', (
        tester,
      ) async {
        await pumpState(
          tester,
          spec.$1,
          spec.$2,
          width: 320,
          scale: maxIosScale,
          height: 400,
        );
        final before = tester.getRect(find.byType(FilledButton));
        final scrollable = find.byType(Scrollable);
        final position = tester
            .state<ScrollableState>(scrollable.first)
            .position;
        expect(
          position.maxScrollExtent,
          greaterThan(0),
          reason: 'на 320×400 при 3,12 текст длиннее экрана',
        );
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        expect(tester.getRect(find.byType(FilledButton)), before);
        // прокрученный текст не залезает под кнопку
        for (final element in find.byType(Text).evaluate()) {
          final text = (element.widget as Text).data;
          if (text == null || text == 'Повторить') continue;
          final box = element.renderObject! as RenderBox;
          final rect = MatrixUtils.transformRect(
            box.getTransformTo(null),
            Offset.zero & box.size,
          );
          expect(
            rect.bottom,
            lessThanOrEqualTo(before.top + 0.5),
            reason: '«$text» налезает на кнопку',
          );
        }
      });

      testWidgets(
        '$name: в обычном масштабе значок и текст по центру над кнопкой',
        (tester) async {
          await pumpState(
            tester,
            spec.$1,
            spec.$2,
            width: 402,
            scale: 1.0,
            height: 874,
          );
          final button = tester.getRect(find.byType(FilledButton));
          final circle = tester.getRect(
            find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration! as BoxDecoration).shape == BoxShape.circle,
            ),
          );
          expect(circle.bottom, lessThan(button.top));
          expect(circle.center.dx, closeTo(201, 0.5));
        },
      );
    });

    testWidgets(
      'блокировка в ожидании: на месте кнопки индикатор той же высоты',
      (tester) async {
        await pumpState(
          tester,
          const AuthLocked(busy: true),
          const LockScreen(),
          width: 402,
          scale: 1.0,
          height: 874,
        );
        expect(find.byType(FilledButton), findsNothing);
        final indicator = tester.getRect(find.byType(MoneyLoader));
        expect(
          indicator.size,
          const Size.square(72),
        ); // блокировка: индикатор крупный, как заставка
        expect(indicator.bottom, lessThanOrEqualTo(874 - 16));
        expect(indicator.center.dy, greaterThan(874 - 16 - 52));
      },
    );
  });

  group('экран кода: метка поля для чтения с экрана и строка под кнопкой', () {
    testWidgets(
      'видимой подписи «Код активации» над полем нет, строка о Face ID под кнопкой',
      (tester) async {
        tester.view.physicalSize = const Size(402, 874);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await pumpScreen(tester, AuthFixture(stored: null));
        // ни одного видимого текста ровно «Код активации» (заголовок экрана другой: «Введите код активации»)
        expect(find.text('Код активации'), findsNothing);
        expect(find.textContaining('Код активации'), findsNothing);
        final note = find.text(
          'Дальше на этом телефоне вход будет по Face ID или код-паролю',
        );
        expect(note, findsOneWidget);
        expect(
          tester.getRect(note).top,
          greaterThanOrEqualTo(
            tester.getRect(find.byType(FilledButton)).bottom,
          ),
        );
        final noteStyle = tester.widget<Text>(note).style!;
        expect(noteStyle.fontSize, 13);
        expect(noteStyle.color, AppColors.textSecondary);
        // под заголовком и пояснением идёт сразу поле: между пояснением и полем один отступ 24, подписи нет
        final hint = tester.getRect(
          find.textContaining('Код выдаёт поддержка'),
        );
        expect(
          tester.getRect(find.byType(TextField)).top - hint.bottom,
          lessThan(40),
        );
      },
    );

    testWidgets(
      'для чтения с экрана у поля метка «Код активации», одним узлом и без дублей',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpScreen(tester, AuthFixture(stored: null));
        expect(find.bySemanticsLabel(RegExp('Код активации')), findsOneWidget);
        final data = tester
            .getSemantics(find.byType(TextField))
            .getSemanticsData();
        expect(data.label, contains('Код активации'));
        expect(data.flagsCollection.isTextField, isTrue);
        handle.dispose();
      },
    );

    // Замер B1.1 (Roboto, без вырезов и панелей: у настоящего телефона верхняя и нижняя вставки сдвигают всё ниже).
    // Ниже видимой части: поле и/или «Войти» не помещаются целиком в высоту экрана. Ничего не чинится, список ждёт решения.
    //   320×568, 2,0: поле 496–550 видно, «Войти» 566–618 ниже края 568
    //   320×568, 3,12: поле 783–837 и «Войти» 853–922 ниже края 568
    //   360×640, 3,12: поле 654–712 и «Войти» 728–797 ниже края 640
    //   375×667, 3,12: поле 654–714 и «Войти» 730–799 ниже края 667
    // 360×640 и 375×667 при 1,0 и 2,0, а также 402×874 при всех трёх масштабах: поле и «Войти» помещаются.
    const belowFold = {
      '320×568|2.0',
      '320×568|3.12',
      '360×640|3.12',
      '375×667|3.12',
    };
    for (final size in const [
      Size(320, 568),
      Size(360, 640),
      Size(375, 667),
      Size(402, 874),
    ]) {
      for (final scale in const [1.0, 2.0, maxIosScale]) {
        final id =
            '${size.width.toInt()}×${size.height.toInt()}|${scale == maxIosScale ? '3.12' : scale}';
        testWidgets('поле и «Войти» на первом экране: $id', (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          await pumpScreen(tester, AuthFixture(stored: null));
          final field = tester.getRect(find.byType(TextField));
          final button = tester.getRect(find.byType(FilledButton));
          final visible =
              field.bottom <= size.height && button.bottom <= size.height;
          expect(
            visible,
            !belowFold.contains(id),
            reason:
                'поле ${field.top}..${field.bottom}, кнопка ${button.top}..${button.bottom} из ${size.height}',
          );
        });
      }
    }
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
