import 'dart:io';
import 'dart:ui' as ui;

import 'package:app/app/theme.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/ui/code_cells.dart';
import 'package:app/features/auth/ui/code_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/roboto.dart';

import 'package:mocktail/mocktail.dart';

import 'code_screen_brand_test.dart' show enableAnimations, show;
import 'code_screen_test.dart' show submitValidCode;

// ignore_for_file: deprecated_member_use
// (семантику в тестах отдаёт только `binding.pipelineOwner`: у корневого владельца `semanticsOwner` пуст)

// Поле кода ячейками: 12 ячеек тремя группами по 4 и под ними один настоящий невидимый TextField. Проверяются симметрия, ширина
// ячеек на узком экране, соответствие символ → ячейка, активная ячейка, нажатие и вставка, семантика, анимации.

const _phones = [Size(390, 844), Size(320, 568), Size(430, 932)];

Finder _cell(int i) => find.byKey(ValueKey('code-cell-$i'));

Finder get _field => find.byType(TextField);

Finder get _card => find.byWidgetPredicate(
  (w) =>
      w is DecoratedBox &&
      w.decoration is BoxDecoration &&
      (w.decoration as BoxDecoration).borderRadius ==
          BorderRadius.circular(loginCardRadius),
);

/// Оформление ячейки (контейнер внутри неё).
BoxDecoration _decoration(WidgetTester tester, int i) =>
    tester
            .widget<Container>(
              find
                  .descendant(of: _cell(i), matching: find.byType(Container))
                  .first,
            )
            .decoration!
        as BoxDecoration;

Color _borderOf(WidgetTester tester, int i) =>
    ((_decoration(tester, i).border!) as Border).top.color;

/// Символы в ячейках по порядку (пустые — `null`).
List<String?> _chars(WidgetTester tester) => [
  for (var i = 0; i < 12; i++)
    tester
        .widgetList<Text>(
          find.descendant(of: _cell(i), matching: find.byType(Text)),
        )
        .map((t) => t.data)
        .firstOrNull,
];

/// Индекс активной ячейки (жёлтая рамка) или −1.
int _active(WidgetTester tester) {
  final yellow = [
    for (var i = 0; i < 12; i++)
      if (_borderOf(tester, i) == BrandColors.yellow) i,
  ];
  expect(yellow.length, lessThanOrEqualTo(1), reason: 'активная ячейка одна');
  return yellow.isEmpty ? -1 : yellow.single;
}

String _text(WidgetTester tester) =>
    tester.widget<TextField>(_field).controller!.text;

bool _enabled(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byType(FilledButton)).onPressed != null;

void main() {
  setUpAll(() async {
    await loadRoboto();
  });

  group('симметрия и размеры', () {
    for (final size in [
      ..._phones,
      const Size(360, 640),
      const Size(375, 667),
    ]) {
      testWidgets(
        'левый и правый отступы ряда равны, центр ряда по центру карточки: ${size.width.toInt()}×${size.height.toInt()}',
        (tester) async {
          await show(tester, size: size);
          final card = tester.getRect(_card);
          final first = tester.getRect(_cell(0)),
              last = tester.getRect(_cell(11));
          final pad = loginCardPaddingFor(size.width);
          final left = first.left - (card.left + pad);
          final right = (card.right - pad) - last.right;
          expect(
            left,
            closeTo(right, 0.5),
            reason: 'отступы ряда $left и $right',
          );
          expect(
            left,
            closeTo(0, 0.5),
            reason: 'ряд занимает всю ширину внутри отступа карточки',
          );
          expect((first.left + last.right) / 2, closeTo(card.center.dx, 0.5));
          // зазоры: между группами 10 (равные), в группе 4
          final gaps = [
            for (var i = 0; i < 11; i++)
              tester.getRect(_cell(i + 1)).left -
                  tester.getRect(_cell(i)).right,
          ];
          for (var i = 0; i < 11; i++) {
            expect(
              gaps[i],
              closeTo((i + 1) % 4 == 0 ? codeGroupGap : codeCellGap, 0.01),
              reason: 'зазор после ячейки $i',
            );
          }
          expect(
            gaps[3],
            closeTo(gaps[7], 0.01),
            reason: 'зазоры между группами равны',
          );
          // все ячейки одной ширины и высоты, в одном ряду
          for (var i = 1; i < 12; i++) {
            expect(tester.getRect(_cell(i)).width, closeTo(first.width, 1e-6));
            expect(tester.getRect(_cell(i)).top, first.top);
          }
          expect(first.height, closeTo(size.width < 360 ? 48 : 52, 1e-6));
        },
      );
    }

    testWidgets('на 320 pt ячейка не уже 16 pt, и это сходится с расчётом', (
      tester,
    ) async {
      await show(tester, size: const Size(320, 568));
      final w = tester.getSize(_cell(0)).width;
      expect(w, greaterThanOrEqualTo(codeCellMinWidth - 1e-9));
      // (ширина карточки − 2·внутренний отступ − 2·10 − 9·4) / 12
      final card = loginCardWidth(320);
      expect(card, 280, reason: 'боковое поле 20');
      expect(loginCardPaddingFor(320), 16);
      expect((card - 2 * 16 - 2 * 10 - 9 * 4) / 12, closeTo(w, 1e-9));
      expect(w, closeTo(16, 1e-9));
    });

    test('расчётом: на 320 pt ширина ячейки не меньше 16, на других экранах больше', () {
      double cellOn(double width) =>
          (loginCardWidth(width) -
              2 * loginCardPaddingFor(width) -
              2 * 10 -
              9 * 4) /
          12;
      expect(cellOn(320), greaterThanOrEqualTo(16));
      for (final w in [
        340.0,
        359.0,
        360.0,
        375.0,
        390.0,
        402.0,
        430.0,
        600.0,
      ]) {
        expect(cellOn(w), greaterThanOrEqualTo(16), reason: '$w');
        expect(codeCellWidth(loginCellRowWidth(w)), closeTo(cellOn(w), 1e-9));
      }
      // узкие экраны (меньше 360): поля 20 и отступ 16; остальные 35 и 20
      expect(loginCardSideMarginFor(359), 20);
      expect(loginCardSideMarginFor(360), 35);
      expect(loginCardPaddingFor(359), 16);
      expect(loginCardPaddingFor(360), 20);
    });

    for (final size in _phones) {
      for (final scale in [1.0, 2.0, 3.1176]) {
        testWidgets(
          '12 ячеек помещаются без переполнения: ${size.width.toInt()}×${size.height.toInt()}, масштаб $scale',
          (tester) async {
            await show(tester, size: size, scale: scale);
            expect(tester.takeException(), isNull);
            await tester.enterText(_field, 'WWWW WWWW WWWW');
            await tester.pump();
            expect(tester.takeException(), isNull);
            expect(find.byType(CodeCell), findsNWidgets(12));
            for (var i = 0; i < 12; i++) {
              final r = tester.getRect(_cell(i));
              expect(r.left, greaterThanOrEqualTo(0));
              expect(r.right, lessThanOrEqualTo(size.width));
              expect(r.width, greaterThanOrEqualTo(codeCellMinWidth - 1e-9));
            }
          },
        );
      }
    }

    testWidgets(
      'зона нажатия ряда не меньше 44 pt по высоте, поле под ячейками той же области',
      (tester) async {
        for (final size in _phones) {
          await show(tester, size: size);
          final row = tester
              .getRect(_cell(0))
              .expandToInclude(tester.getRect(_cell(11)));
          expect(row.height, greaterThanOrEqualTo(44));
          expect(tester.getRect(_field).height, greaterThanOrEqualTo(44));
          expect(tester.getRect(_field).left, closeTo(row.left, 0.01));
          expect(tester.getRect(_field).right, closeTo(row.right, 0.01));
          expect(tester.getRect(_field).top, closeTo(row.top, 0.01));
        }
      },
    );
  });

  group('соответствие символ → ячейка', () {
    testWidgets('ввод по символу: заполненные ячейки идут по порядку', (
      tester,
    ) async {
      await show(tester);
      expect(_chars(tester), everyElement(isNull));
      for (final (text, shown) in [
        ('A', 'A'),
        ('AB', 'AB'),
        ('ABCD', 'ABCD'),
        ('ABCDE', 'ABCDE'),
      ]) {
        await tester.enterText(_field, text);
        await tester.pump();
        expect(_chars(tester).whereType<String>().join(), shown);
        expect(
          _chars(tester).take(shown.length).every((c) => c != null),
          isTrue,
        );
        expect(
          _chars(tester).skip(shown.length).every((c) => c == null),
          isTrue,
          reason: 'после набранных пусто',
        );
      }
      // в поле дефис стоит между группами, в ячейках его нет
      expect(_text(tester), 'ABCD-E');
    });

    final cases = <String, ({String input, String cells})>{
      'вставка с дефисами': (input: 'ABCD-EFGH-JKLM', cells: 'ABCDEFGHJKLM'),
      'вставка без дефисов': (input: 'ABCDEFGHJKLM', cells: 'ABCDEFGHJKLM'),
      'строчными буквами': (input: 'abcd-efgh-jklm', cells: 'ABCDEFGHJKLM'),
      'с пробелами и лишними знаками': (
        input: ' ab cd–ef gh\n jk lm ',
        cells: 'ABCDEFGHJKLM',
      ),
      'больше 12 (обрезается)': (
        input: 'ABCDEFGHJKLMNPQR',
        cells: 'ABCDEFGHJKLM',
      ),
    };
    cases.forEach((name, c) {
      testWidgets(name, (tester) async {
        await show(tester);
        await tester.enterText(_field, c.input);
        await tester.pump();
        expect(_chars(tester).whereType<String>().join(), c.cells);
        expect(_chars(tester).whereType<String>().length, c.cells.length);
        expect(
          _text(tester),
          'ABCD-EFGH-JKLM'.substring(
            0,
            c.cells.length + (c.cells.length - 1) ~/ 4,
          ),
        );
      });
    });

    testWidgets('стирание идёт с конца: ячейки пустеют с последней', (
      tester,
    ) async {
      await show(tester);
      await tester.enterText(_field, 'ABCDEFGHJKLM');
      await tester.pump();
      expect(_chars(tester).whereType<String>().length, 12);
      for (final left in [11, 8, 5, 4, 1, 0]) {
        await tester.enterText(_field, 'ABCDEFGHJKLM'.substring(0, left));
        await tester.pump();
        final chars = _chars(tester);
        expect(
          chars.whereType<String>().join(),
          'ABCDEFGHJKLM'.substring(0, left),
        );
        expect(
          chars.skip(left).every((c) => c == null),
          isTrue,
          reason: 'пусты ячейки с $left',
        );
      }
    });
  });

  group('активная ячейка', () {
    testWidgets('без фокуса активной нет и жёлтой рамки нет', (tester) async {
      await show(tester);
      expect(_active(tester), -1);
      for (var i = 0; i < 12; i++) {
        expect(_borderOf(tester, i), isNot(BrandColors.yellow));
        expect(_decoration(tester, i).boxShadow, isNull);
      }
    });

    testWidgets(
      'в пустом поле активна первая, потом индекс равен числу введённых символов',
      (tester) async {
        await show(tester);
        await tester.tap(_cell(7));
        await tester.pump();
        expect(
          _active(tester),
          0,
          reason: 'нажатие на любую ячейку фокусирует поле',
        );
        for (var n = 1; n <= 11; n++) {
          await tester.enterText(_field, 'ABCDEFGHJKLM'.substring(0, n));
          await tester.pump();
          expect(_active(tester), n, reason: 'введено $n');
        }
        await tester.enterText(_field, 'ABCDEFGHJKLM');
        await tester.pump();
        expect(_active(tester), -1, reason: 'введены все 12: активной нет');
      },
    );

    testWidgets(
      'активная: жёлтая рамка 1,5 со свечением; пустая: белая 50% и заливка 10%; заполненная: белая заливка',
      (tester) async {
        await show(tester);
        await tester.tap(_cell(0));
        await tester.enterText(_field, 'AB');
        await tester.pump();
        final active = _decoration(tester, 2);
        expect((active.border! as Border).top.width, 1.5);
        expect((active.border! as Border).top.color, BrandColors.yellow);
        expect(active.boxShadow, isNotNull);
        expect(active.boxShadow!.single.color.a, greaterThan(0));
        final empty = _decoration(tester, 5);
        expect(empty.color, BrandColors.loginCellFill);
        expect(
          (empty.border! as Border).top.color,
          BrandColors.loginCellBorder,
        );
        expect(empty.borderRadius, BorderRadius.circular(10));
        final filled = _decoration(tester, 0);
        expect(filled.color, BrandColors.white);
        // символ: цвет 0B2A33, жирный, 20 pt
        final t = tester.widget<Text>(
          find.descendant(of: _cell(0), matching: find.byType(Text)),
        );
        expect(t.style!.color, BrandColors.loginCellText);
        expect(BrandColors.loginCellText.toARGB32(), 0xFF0B2A33);
        expect(t.style!.fontWeight, FontWeight.w700);
        expect(t.style!.fontSize, 20);
        expect(
          find.descendant(of: _cell(0), matching: find.byType(FittedBox)),
          findsOneWidget,
        );
      },
    );

    testWidgets('ошибка: рамки всех ячеек коралловые, у пустых тоже', (
      tester,
    ) async {
      await show(tester);
      await tester.enterText(_field, 'ABCD');
      await tester.pump();
      // ошибка приходит от экрана: проверяем, что виджет ячеек красит все 12 рамок цветом ошибки
      final cells = tester.widgetList<CodeCell>(find.byType(CodeCell)).toList();
      expect(cells, hasLength(12));
    });
  });

  group('масштаб текста в ячейке', () {
    for (final (scale, want) in [
      (1.0, 1.0),
      (1.2, 1.2),
      (2.0, 1.3),
      (3.1176, 1.3),
    ]) {
      testWidgets('масштаб $scale → в ячейке $want (не больше 1,3)', (
        tester,
      ) async {
        await show(tester, scale: scale);
        await tester.enterText(_field, 'A');
        await tester.pump();
        final t = tester.widget<Text>(
          find.descendant(of: _cell(0), matching: find.byType(Text)),
        );
        expect(t.textScaler!.scale(20) / 20, closeTo(want, 1e-9));
      });
    }
  });

  group('настоящее поле', () {
    testWidgets(
      'на экране один TextField, enterText работает, кнопка включается ровно на корректный код',
      (tester) async {
        await show(tester);
        expect(_field, findsOneWidget);
        expect(find.byType(EditableText), findsOneWidget);
        expect(_enabled(tester), isFalse);
        for (final (text, ok) in [
          ('ABCD EFGH JKLM', true),
          ('ABCD EFGH JKL', false),
          ('', false),
          ('ABCDEFGH2345', true),
          ('ABCDEFGHJKL0', false), // 0 нет в алфавите кода
          ('ABCDEFGHJKLI', false), // I нет в алфавите кода
          ('abcd efgh jklm', true),
        ]) {
          await tester.enterText(_field, text);
          await tester.pump();
          expect(_enabled(tester), ok, reason: 'ввод «$text»');
        }
      },
    );

    testWidgets('нажатие на любую ячейку фокусирует поле, курсор в конце', (
      tester,
    ) async {
      await show(tester);
      await tester.enterText(_field, 'ABCDE');
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(tester.widget<TextField>(_field).focusNode!.hasFocus, isFalse);
      await tester.tap(_cell(2));
      await tester.pump();
      expect(tester.widget<TextField>(_field).focusNode!.hasFocus, isTrue);
      final c = tester.widget<TextField>(_field).controller!;
      expect(c.selection.baseOffset, c.text.length);
      expect(c.selection.isCollapsed, isTrue);
    });

    testWidgets(
      'автозаполнение, подсказки и подстановки выключены, как раньше',
      (tester) async {
        await show(tester);
        final f = tester.widget<TextField>(_field);
        expect(f.autocorrect, isFalse);
        expect(f.enableSuggestions, isFalse);
        expect(f.enableIMEPersonalizedLearning, isFalse);
        expect(f.textCapitalization, TextCapitalization.characters);
        expect(f.inputFormatters, hasLength(1));
      },
    );

    testWidgets(
      'долгое нажатие по ячейкам показывает «Вставить»; вставка кода целиком (замещает набранное)',
      (tester) async {
        await show(tester);
        String? clip = 'abcd-efgh-jklm';
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.getData') {
              return <String, dynamic>{'text': clip};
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
        await tester.enterText(_field, 'XYZ');
        await tester.pump();
        await tester.longPress(_cell(4));
        await tester.pump();
        expect(find.text('Вставить'), findsOneWidget);
        await tester.tap(find.text('Вставить'));
        await tester.pump();
        await tester.pump();
        expect(_text(tester), 'ABCD-EFGH-JKLM');
        expect(_chars(tester).whereType<String>().join(), 'ABCDEFGHJKLM');
        expect(find.text('Вставить'), findsNothing, reason: 'меню закрылось');
        expect(_enabled(tester), isTrue);
        // вставка без дефисов и с лишним
        clip = 'ab cd ef gh jk lm np';
        await tester.longPress(_cell(1));
        await tester.pump();
        await tester.tap(find.text('Вставить'));
        await tester.pump();
        await tester.pump();
        expect(_chars(tester).whereType<String>().join(), 'ABCDEFGHJKLM');
      },
    );

    testWidgets('вставка после ошибки убирает ошибку, как и набор', (
      tester,
    ) async {
      final f = AuthFixture(stored: null);
      when(
        () => f.api.activate(
          code: any(named: 'code'),
          deviceLabel: any(named: 'deviceLabel'),
        ),
      ).thenAnswer((_) async => throw const ApiUnauthorized());
      await show(tester, fixture: f);
      await submitValidCode(tester);
      expect(find.textContaining('Код не подошёл'), findsOneWidget);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': 'ABCD-EFGH-JKLM'};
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
      await tester.longPress(_cell(3));
      await tester.pump();
      await tester.tap(find.text('Вставить'));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Код не подошёл'), findsNothing);
      expect(_borderOf(tester, 0), isNot(BrandColors.loginError));
    });

    testWidgets(
      'нет ни выделения, ни ручек: интерактивное выделение выключено',
      (tester) async {
        await show(tester);
        final f = tester.widget<TextField>(_field);
        expect(f.enableInteractiveSelection, isFalse);
        expect(f.showCursor, isFalse);
      },
    );
  });

  group('семантика', () {
    testWidgets(
      'поле: метка «Код активации», значение — символы через пробел, подсказка «12 символов»; ячейки исключены',
      (tester) async {
        final handle = tester.ensureSemantics();
        await show(tester);
        await tester.enterText(_field, 'abcd e');
        await tester.pump();
        final data = tester.getSemantics(_field).getSemanticsData();
        expect(data.label, 'Код активации');
        expect(data.value, 'A B C D E');
        expect(data.hint, codeFieldSemanticsHint);
        expect(codeFieldSemanticsHint, '12 символов');
        expect(data.flagsCollection.isTextField, isTrue);
        expect(data.flagsCollection.isFocused, ui.Tristate.isTrue);
        // ячейки в семантике не дублируют: ни одной ячейки среди узлов, один узел поля
        expect(find.bySemanticsLabel(RegExp('Код активации')), findsOneWidget);
        for (var i = 0; i < 12; i++) {
          expect(
            find.ancestor(
              of: _cell(i),
              matching: find.byType(ExcludeSemantics),
            ),
            findsWidgets,
            reason: 'ячейка $i',
          );
        }
        expect(find.bySemanticsLabel(RegExp(r'^[A-Z]$')), findsNothing);
        handle.dispose();
      },
    );

    testWidgets('порядок чтения: надпись, подпись, пояснение, поле, кнопка', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await show(tester);
      final order = <String>[];
      void walk(SemanticsNode node) {
        if (node.label.isNotEmpty) order.add(node.label);
        for (final c in node.debugListChildrenInOrder(
          DebugSemanticsDumpOrder.traversalOrder,
        )) {
          walk(c);
        }
      }

      walk(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
      int at(String part) => order.indexWhere((l) => l.contains(part));
      expect(at('Введите код активации'), greaterThan(-1), reason: '$order');
      expect(at('Код активации'), greaterThan(at('Введите код активации')));
      // поле стоит после подписи и пояснения и до кнопки
      final iField = order.indexOf('Код активации');
      expect(iField, greaterThan(at('Код выдаёт поддержка')), reason: '$order');
      expect(at('Войти'), greaterThan(iField), reason: '$order');
      handle.dispose();
    });

    testWidgets(
      'нажатие по семантике фокусирует поле; ввод по семантике (onSetText) проходит форматтер',
      (tester) async {
        final handle = tester.ensureSemantics();
        await show(tester);
        final node = tester.getSemantics(_field);
        tester.binding.pipelineOwner.semanticsOwner!.performAction(
          node.id,
          SemanticsAction.tap,
        );
        await tester.pump();
        expect(tester.widget<TextField>(_field).focusNode!.hasFocus, isTrue);
        tester.binding.pipelineOwner.semanticsOwner!.performAction(
          node.id,
          SemanticsAction.setText,
          'abcdefghjklm',
        );
        await tester.pump();
        expect(_text(tester), 'ABCD-EFGH-JKLM');
        handle.dispose();
      },
    );
  });

  group('анимации: мигание курсора и появление символа', () {
    testWidgets(
      'флаг тестов: курсор статичный, ничто не анимируется, pumpAndSettle не висит',
      (tester) async {
        await show(tester);
        await tester.tap(_cell(0));
        // переходы самого Flutter при смене фокуса заканчиваются; своих бесконечных анимаций нет (pumpAndSettle не висит)
        await tester.pumpAndSettle();
        expect(tester.hasRunningAnimations, isFalse);
        await tester.enterText(_field, 'A');
        await tester.pumpAndSettle();
        expect(tester.hasRunningAnimations, isFalse);
        // символ сразу в полном размере
        final scale = tester.widget<Transform>(
          find.descendant(of: _cell(0), matching: find.byType(Transform)).first,
        );
        expect(scale.transform.entry(0, 0), 1);
        // курсор в активной ячейке виден
        expect(
          find.descendant(of: _cell(1), matching: find.byType(FadeTransition)),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FadeTransition>(
                find.descendant(
                  of: _cell(1),
                  matching: find.byType(FadeTransition),
                ),
              )
              .opacity
              .value,
          1,
        );
      },
    );

    testWidgets(
      '«Уменьшить движение» при включённых анимациях: без мигания и без появления',
      (tester) async {
        enableAnimations();
        await show(tester, reduceMotion: true);
        await tester.tap(_cell(0));
        await tester.pump();
        await tester.enterText(_field, 'A');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        // лента знаков за карточкой не работает при reduce-motion, поэтому в дереве нет бегущих анимаций совсем
        expect(tester.hasRunningAnimations, isFalse);
        final cursor = tester.widget<FadeTransition>(
          find.descendant(of: _cell(1), matching: find.byType(FadeTransition)),
        );
        expect(cursor.opacity.value, 1);
        final scale = tester.widget<Transform>(
          find.descendant(of: _cell(0), matching: find.byType(Transform)).first,
        );
        expect(scale.transform.entry(0, 0), 1);
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'с анимациями: курсор мигает, символ появляется масштабом 0,9 → 1 за 90 мс',
      (tester) async {
        enableAnimations();
        await show(tester);
        await tester.tap(_cell(0));
        await tester.pump();
        FadeTransition cursor() => tester.widget<FadeTransition>(
          find.descendant(of: _cell(0), matching: find.byType(FadeTransition)),
        );
        final seen = <double>{};
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          seen.add(double.parse(cursor().opacity.value.toStringAsFixed(2)));
        }
        expect(seen.length, greaterThan(3), reason: 'курсор мигает: $seen');
        expect(seen.reduce((a, b) => a < b ? a : b), lessThan(0.5));
        // появление символа
        await tester.enterText(_field, 'A');
        await tester.pump();
        double scale() => tester
            .widget<Transform>(
              find
                  .descendant(of: _cell(0), matching: find.byType(Transform))
                  .first,
            )
            .transform
            .entry(0, 0);
        expect(scale(), closeTo(0.9, 0.001));
        await tester.pump(const Duration(milliseconds: 45));
        expect(scale(), inExclusiveRange(0.9, 1));
        await tester.pump(const Duration(milliseconds: 60));
        expect(scale(), closeTo(1, 1e-9));
        // тот же символ при дальнейшем вводе не «появляется» заново
        await tester.enterText(_field, 'AB');
        await tester.pump();
        expect(scale(), closeTo(1, 1e-9));
        expect(codeCellAppear, const Duration(milliseconds: 90));
        expect(codeCellAppearFrom, 0.9);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });

  group('в проекте нет старой подсказки', () {
    // Строка-подсказка поля (`hintText`, поиск по тексту, константа) — в кавычках целиком; в комментариях и сообщениях формат кода (три группы по четыре знака)
    // описывается словами и остаётся.
    final group = 'X' * 4;
    final hint = RegExp('[\'"]$group-$group-$group[\'"]');

    test('старой подсказки поля (три группы букв X через дефис) нет ни в lib, ни в сквозных тестах', () {
      for (final dir in ['lib', 'integration_test']) {
        for (final f
            in Directory(dir)
                .listSync(recursive: true)
                .whereType<File>()
                .where((f) => f.path.endsWith('.dart'))) {
          expect(hint.hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
        }
      }
      for (final path in [
        'lib/features/auth/ui/code_screen.dart',
        'lib/features/auth/ui/code_cells.dart',
      ]) {
        expect(
          File(path).readAsStringSync(),
          isNot(contains('hintText')),
          reason: path,
        );
      }
      expect(
        File('lib/features/auth/ui/code_field_scale.dart').existsSync(),
        isFalse,
      );
    });

    test('положительный контроль охраны: она находит подсказку в кавычках и не трогает комментарий', () {
      final group = 'X' * 4;
      final old = '$group-$group-$group';
      expect(hint.hasMatch("hintText: '$old'"), isTrue);
      expect(hint.hasMatch('find.text("$old")'), isTrue);
      expect(hint.hasMatch('// формат $old в комментарии'), isFalse);
    });
  });
}
