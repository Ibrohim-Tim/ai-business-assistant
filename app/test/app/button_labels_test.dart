import 'package:app/app/button_label.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/ui/pin_setup_screens.dart';
import 'package:app/features/auth/ui/retry_screen.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderBox, RenderParagraph;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/auth/ui/code_screen_test.dart' show pumpScreen;
import '../features/deadlines/ui/deadlines_screen_test.dart' show pumpDeadlines;
import '../features/more/ui/more_screen_test.dart' show pumpMore;
import '../features/subscription/ui/expired_screen_test.dart' as expired;
import '../features/overview/ui/overview_screen_test.dart' as overview;
import '../support/auth_fixture.dart';
import '../features/charts/ui/charts_screen_test.dart' show pumpCharts;
import '../support/charts_fixture.dart';
import '../support/deadlines_fixture.dart';
import '../support/overview_fixture.dart';
import '../support/roboto.dart';

// Подпись каждой кнопки не рвётся посреди слова ни при каком масштабе: она одна строка, которая уменьшается по ширине, только
// если не влезает. Масштаб текста кнопки не ограничивается, высота кнопки не меньше 44 и не уменьшается с ростом масштаба.

class MockAuthCubit extends MockCubit<AuthState> implements AuthCubit {}

const List<double> widths = [360, 402];
const double maxIosScale = 3.1176;
const List<double> scales = [1.0, 2.0, maxIosScale];

/// Все кнопки на экране (FilledButton, OutlinedButton, TextButton, ElevatedButton): [ButtonStyleButton].
List<Element> buttons() =>
    find.byWidgetPredicate((w) => w is ButtonStyleButton).evaluate().toList();

String labelOf(Element button) =>
    ((button.widget as ButtonStyleButton).child! as ButtonLabel).text;

/// Проверка одной кнопки; возвращает её высоту.
double checkButton(
  WidgetTester tester,
  Element button,
  double width,
  double scale,
  String where,
) {
  final widget = button.widget as ButtonStyleButton;
  // каждая подпись сделана через ButtonLabel: FittedBox со scaleDown вокруг одной строки
  expect(
    widget.child,
    isA<ButtonLabel>(),
    reason: '$where: подпись кнопки не ButtonLabel',
  );
  final label = labelOf(button);
  final fitted = find.descendant(
    of: find.byWidget(widget),
    matching: find.byType(FittedBox),
  );
  expect(fitted, findsOneWidget, reason: '$where: «$label» без FittedBox');
  expect(tester.widget<FittedBox>(fitted).fit, BoxFit.scaleDown);
  // подпись в одну строку: высота абзаца не больше одной строки
  final paragraph =
      find
              .descendant(of: fitted, matching: find.byType(RichText))
              .evaluate()
              .first
              .renderObject!
          as RenderParagraph;
  expect(
    paragraph.getMinIntrinsicHeight(double.infinity),
    closeTo(paragraph.size.height, 0.5),
    reason: '$where: «$label» перенесена на вторую строку',
  );
  // подпись из нескольких слов («Проверить оплату») тоже одна строка: перенос между словами исключён проверкой выше, поэтому
  // разрыва посреди слова нет, а ширину по рамке кнопки проверяют следующие утверждения
  // подпись целиком внутри кнопки по ширине (не вылезает за её рамку)
  final box = button.renderObject! as RenderBox;
  final buttonRect = MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
  final textRect = MatrixUtils.transformRect(
    paragraph.getTransformTo(null),
    Offset.zero & paragraph.size,
  );
  expect(
    textRect.left,
    greaterThanOrEqualTo(buttonRect.left - 0.5),
    reason: '$where: «$label» левее кнопки',
  );
  expect(
    textRect.right,
    lessThanOrEqualTo(buttonRect.right + 0.5),
    reason: '$where: «$label» правее кнопки',
  );
  expect(buttonRect.left, greaterThanOrEqualTo(-0.5));
  expect(
    buttonRect.right,
    lessThanOrEqualTo(width + 0.5),
    reason: '$where: кнопка шире экрана',
  );
  // уменьшенная подпись остаётся читаемой: итоговый размер не меньше 14 pt
  final fontSize = (paragraph.text as TextSpan).style!.fontSize!;
  final fit = textRect.width / (paragraph.size.width);
  expect(
    fontSize * scale * fit,
    greaterThanOrEqualTo(14),
    reason: '$where: «$label» мельче 14 pt',
  );
  expect(
    box.size.height,
    greaterThanOrEqualTo(44),
    reason: '$where: цель касания ниже 44 pt',
  );
  return box.size.height;
}

void main() {
  setUpAll(loadRoboto);

  Future<void> pumpAuth(
    WidgetTester tester,
    AuthState state,
    Widget screen,
    double width,
    double scale,
  ) async {
    tester.view.physicalSize = Size(width, 4000);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final cubit = MockAuthCubit();
    whenListen(cubit, const Stream<AuthState>.empty(), initialState: state);
    await tester.pumpWidget(
      BlocProvider<AuthCubit>.value(
        value: cubit,
        child: MaterialApp(theme: buildAppTheme(), home: screen),
      ),
    );
    await tester.pump();
  }

  for (final width in widths) {
    final heights = <String, List<double>>{};
    for (final scale in scales) {
      final where = 'ширина $width, масштаб $scale';
      Future<void> check(
        WidgetTester tester,
        String screen,
        List<String> expectedLabels,
      ) async {
        expect(tester.takeException(), isNull, reason: '$screen, $where');
        final found = buttons();
        expect(
          [for (final b in found) labelOf(b)],
          expectedLabels,
          reason: '$screen, $where: набор кнопок',
        );
        for (final b in found) {
          final h = checkButton(tester, b, width, scale, '$screen, $where');
          heights.putIfAbsent('$screen|${labelOf(b)}', () => []).add(h);
        }
      }

      testWidgets('код активации: «Войти», $where', (tester) async {
        tester.view.physicalSize = Size(width, 4000);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await pumpScreen(tester, AuthFixture(stored: null));
        await check(tester, 'код', ['Войти']);
      });

      testWidgets('предложение Face ID: обе кнопки, $where', (tester) async {
        await pumpAuth(
          tester,
          const AuthOfferingFaceId(),
          const FaceIdOfferScreen(),
          width,
          scale,
        );
        await check(tester, 'предложение Face ID', [
          'Включить Face ID',
          'Не сейчас',
        ]);
      });

      for (final reason in UnavailableReason.values) {
        testWidgets('нет связи ${reason.name}: «Повторить», $where', (
          tester,
        ) async {
          await pumpAuth(
            tester,
            AuthUnavailable(reason),
            const RetryScreen(),
            width,
            scale,
          );
          await check(tester, 'нет связи', ['Повторить']);
        });
      }

      testWidgets('«Оплата истекла»: «Проверить оплату», $where', (
        tester,
      ) async {
        await expired.pumpExpired(
          tester,
          expired.inactive(expired.allPayment),
          width: width,
          height: 4000,
          scale: scale,
        );
        await check(tester, 'оплата истекла', ['Проверить оплату']);
      });

      testWidgets('«Сроки»: «Повторить» при ошибке, $where', (tester) async {
        await pumpDeadlines(
          tester,
          DeadlinesFixture()..throws(const ApiNetworkError()),
          size: Size(width, 12000),
          textScale: scale,
        );
        await check(tester, 'сроки', ['Повторить']);
      });

      testWidgets('«Ещё»: строка «Выйти» устроена как подпись кнопки, $where', (
        tester,
      ) async {
        await pumpMore(tester, size: Size(width, 12000), textScale: scale);
        // это строка списка, а не ButtonStyleButton, но подпись у неё та же: одна строка, уменьшается по ширине
        expect(buttons(), isEmpty);
        final row = find.byKey(const Key('logout'));
        final label = find.descendant(
          of: row,
          matching: find.byType(ButtonLabel),
        );
        expect(label, findsOneWidget);
        final fitted = find.descendant(
          of: label,
          matching: find.byType(FittedBox),
        );
        expect(tester.widget<FittedBox>(fitted).fit, BoxFit.scaleDown);
        expect(
          tester.widget<FittedBox>(fitted).alignment,
          Alignment.centerLeft,
        );
        final paragraph =
            find
                    .descendant(of: fitted, matching: find.byType(RichText))
                    .evaluate()
                    .first
                    .renderObject!
                as RenderParagraph;
        expect(
          paragraph.getMinIntrinsicHeight(double.infinity),
          closeTo(paragraph.size.height, 0.5),
        );
        final rowRect = tester.getRect(row);
        final box = MatrixUtils.transformRect(
          paragraph.getTransformTo(null),
          Offset.zero & paragraph.size,
        );
        expect(box.left, greaterThanOrEqualTo(rowRect.left - 0.5));
        expect(box.right, lessThanOrEqualTo(rowRect.right + 0.5));
        expect(rowRect.height, greaterThanOrEqualTo(52));
        expect(tester.takeException(), isNull);
      });

      testWidgets('«Ещё»: диалог выхода — «Отмена» и «Выйти», $where', (
        tester,
      ) async {
        await pumpMore(tester, size: Size(width, 12000), textScale: scale);
        await tester.tap(find.byKey(const Key('logout')));
        await tester.pumpAndSettle();
        await check(tester, 'выход', ['Отмена', 'Выйти']);
      });

      testWidgets('«Обзор»: «Повторить» секций, $where', (tester) async {
        await overview.pumpScreen(
          tester,
          OverviewFixture()
            ..insightThrows(const ApiNetworkError())
            ..balanceThrows(const ApiNetworkError()),
          size: Size(width, 12000),
          textScale: scale,
        );
        await check(tester, 'обзор', ['Повторить', 'Повторить']);
      });

      testWidgets(
        '«Графики»: «3 мес», «6 мес», «12 мес» и «Повторить» карточек, $where',
        (tester) async {
          await pumpCharts(
            tester,
            ChartsFixture()..allThrow(const ApiNetworkError()),
            width: width,
            scale: scale,
            height: 30000,
          );
          // кнопки периода, затем «Повторить» шести карточек (две из них делят один запрос cashflow)
          await check(tester, 'графики', [
            '3 мес',
            '6 мес',
            '12 мес',
            for (var i = 0; i < 6; i++) 'Повторить',
          ]);
        },
      );
    }

    // высота кнопки не уменьшается с ростом масштаба (допуск 1 pt)
    test('высота кнопок не уменьшается с ростом масштаба, ширина $width', () {
      // заполняется тестами выше; при выборочном запуске пусто, и проверка ничего не говорит
      heights.forEach((id, list) {
        for (var i = 1; i < list.length; i++) {
          expect(
            list[i],
            greaterThanOrEqualTo(list[i - 1] - 1),
            reason: '$id: $list',
          );
        }
      });
    });
  }

  testWidgets(
    'подпись не режется и не рвётся и у текстовой кнопки (ButtonLabel в любой кнопке)',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = maxIosScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Column(
              children: [
                TextButton(
                  onPressed: () {},
                  child: const ButtonLabel('Повторить'),
                ),
                ElevatedButton(
                  onPressed: () {},
                  child: const ButtonLabel('Повторить'),
                ),
              ],
            ),
          ),
        ),
      );
      for (final b in buttons()) {
        checkButton(
          tester,
          b,
          360,
          maxIosScale,
          'текстовая и приподнятая кнопка',
        );
      }
    },
  );
}
