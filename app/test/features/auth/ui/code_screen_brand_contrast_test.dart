import 'package:app/app/brand/brand_backdrop.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/ui/code_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/roboto.dart';
import '../../../support/wcag.dart';
import 'code_screen_brand_test.dart' show show;
import 'code_screen_test.dart' show enter, submitValidCode, validInput;

// Контраст каждой пары текст/фон на экране входа. Цвета берутся с настоящего экрана (заливка карточки, цвет текста и кнопки), а
// не из констант теста. Карточка полупрозрачная: её цвет зависит от места градиента под ней, поэтому считается по трём точкам
// градиента (верх, 42%, низ), берётся худший случай. Пороги: 4,5:1 для обычного текста, 3:1 для крупного, графики и выключенного.

const double _normal = 4.5;
const double _large = 3.0;

/// Три цвета градиента из настоящего фона экрана.
List<Color> _gradientColors(WidgetTester tester) {
  final deco = tester
      .widgetList<DecoratedBox>(
        find.descendant(
          of: find.byType(BrandBackdrop),
          matching: find.byType(DecoratedBox),
        ),
      )
      .map((d) => d.decoration)
      .whereType<BoxDecoration>()
      .firstWhere((d) => d.gradient != null);
  return (deco.gradient! as LinearGradient).colors;
}

/// Цвет карточки поверх каждой из трёх точек градиента.
List<Color> _cardOverGradient(WidgetTester tester) {
  final card =
      (tester
                  .widget<DecoratedBox>(
                    find.byWidgetPredicate(
                      (w) =>
                          w is DecoratedBox &&
                          w.decoration is BoxDecoration &&
                          (w.decoration as BoxDecoration).borderRadius ==
                              BorderRadius.circular(loginCardRadius),
                    ),
                  )
                  .decoration
              as BoxDecoration)
          .color!;
  return [for (final g in _gradientColors(tester)) Color.alphaBlend(card, g)];
}

/// Худший (наименьший) контраст цвета [fg] с каждым из [backgrounds]; [fg] с прозрачностью кладётся поверх фона.
double _worst(Color fg, List<Color> backgrounds) {
  var worst = double.infinity;
  for (final bg in backgrounds) {
    final over = Color.alphaBlend(fg, bg);
    final c = wcagContrast(over, bg);
    if (c < worst) worst = c;
  }
  return worst;
}

final Map<String, double> measured = {};

void check(String name, double value, double threshold) {
  measured[name] = value;
  expect(
    value,
    greaterThanOrEqualTo(threshold),
    reason: '$name: ${value.toStringAsFixed(2)}:1, нужно не ниже $threshold:1',
  );
}

void main() {
  setUpAll(() async {
    await loadRoboto();
  });

  tearDownAll(() {
    final lines = measured.entries
        .map((e) => '${e.key}: ${e.value.toStringAsFixed(2)}:1')
        .join('\n');
    // ignore: avoid_print
    print('КОНТРАСТЫ ЭКРАНА ВХОДА\n$lines');
  });

  testWidgets(
    'текст на карточке (подпись, пояснение, сноска) по трём точкам градиента',
    (tester) async {
      await show(tester);
      final card = _cardOverGradient(tester);
      expect(card, hasLength(3));
      Color colorOf(String text) =>
          tester.widget<Text>(find.text(text)).style!.color!;
      check(
        'подпись над полем / карточка',
        _worst(colorOf('Введите код активации'), card),
        _normal,
      );
      check(
        'пояснение / карточка',
        _worst(
          colorOf(
            'Код выдаёт поддержка. Он действует 24 часа и подходит один раз.',
          ),
          card,
        ),
        _normal,
      );
      check(
        'сноска о Face ID / карточка',
        _worst(
          colorOf(
            'Дальше вы придумаете код для входа в приложение на этом телефоне',
          ),
          card,
        ),
        _normal,
      );
    },
  );

  testWidgets('надпись и плашка на градиенте (по трём точкам)', (tester) async {
    await show(tester);
    final g = _gradientColors(tester);
    check('надпись белая / градиент', _worst(BrandColors.white, g), _large);
    check('плашка жёлтая / градиент', _worst(BrandColors.yellow, g), _large);
  });

  testWidgets(
    'ячейки кода: рамка пустой и жёлтая рамка с карточкой, символ на белом',
    (tester) async {
      await show(tester);
      final card = _cardOverGradient(tester);
      // пустая ячейка: рамка белая 50% (цвет берётся с экрана), с карточкой не ниже 3:1 (контраст элементов интерфейса)
      final empty = tester.widget<Container>(
        find
            .descendant(
              of: find.byKey(const ValueKey('code-cell-3')),
              matching: find.byType(Container),
            )
            .first,
      );
      final emptyBorder =
          ((empty.decoration! as BoxDecoration).border! as Border).top.color;
      check(
        'рамка пустой ячейки / карточка',
        _worst(emptyBorder, card),
        _large,
      );
      check(
        'заливка пустой ячейки 10% / карточка (справочно)',
        _worst(BrandColors.loginCellFill, card),
        1.0,
      );
      // активная: жёлтая рамка
      await tester.tap(find.byKey(const ValueKey('code-cell-0')));
      await tester.pump();
      final active = tester.widget<Container>(
        find
            .descendant(
              of: find.byKey(const ValueKey('code-cell-0')),
              matching: find.byType(Container),
            )
            .first,
      );
      final yellow =
          ((active.decoration! as BoxDecoration).border! as Border).top.color;
      check(
        'жёлтая рамка активной ячейки / карточка',
        _worst(yellow, card),
        _large,
      );
      // символ на белом
      await enter(tester, 'a');
      final text = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey('code-cell-0')),
          matching: find.byType(Text),
        ),
      );
      check(
        'символ в ячейке / белая заливка',
        wcagContrast(text.style!.color!, BrandColors.white),
        7.0,
      );
      check('белая ячейка / карточка', _worst(BrandColors.white, card), _large);
    },
  );

  testWidgets('кнопка: включённая и выключенная', (tester) async {
    await show(tester);
    final card = _cardOverGradient(tester);
    final style = tester.widget<FilledButton>(find.byType(FilledButton)).style!;
    final onBg = style.backgroundColor!.resolve({})!;
    final onFg = style.foregroundColor!.resolve({})!;
    check('кнопка включена: текст / жёлтая', wcagContrast(onFg, onBg), _normal);
    check('кнопка включена: жёлтая / карточка', _worst(onBg, card), _large);
    // выключенная: жёлтая 45% поверх карточки, текст 70% поверх неё; худший случай по градиенту
    final offBg = style.backgroundColor!.resolve({WidgetState.disabled})!;
    final offFg = style.foregroundColor!.resolve({WidgetState.disabled})!;
    var worst = double.infinity;
    for (final c in card) {
      final bg = Color.alphaBlend(offBg, c);
      final fg = Color.alphaBlend(offFg, bg);
      worst = worst < wcagContrast(fg, bg) ? worst : wcagContrast(fg, bg);
    }
    check('кнопка выключена: текст 90% / жёлтая 45%', worst, _large);
  });

  testWidgets('ошибка и пояснение после выхода на карточке', (tester) async {
    final f = AuthFixture(stored: null);
    when(
      () => f.api.activate(
        code: any(named: 'code'),
        deviceLabel: any(named: 'deviceLabel'),
      ),
    ).thenAnswer((_) async => throw const ApiUnauthorized());
    await show(tester, fixture: f);
    await submitValidCode(tester);
    final card = _cardOverGradient(tester);
    final error = tester
        .widget<Text>(find.textContaining('Код не подошёл'))
        .style!
        .color!;
    check('ошибка коралловая / карточка', _worst(error, card), _normal);
    final icon = tester
        .widget<Icon>(find.byIcon(Icons.warning_amber_rounded))
        .color!;
    check('значок ошибки / карточка', _worst(icon, card), _large);
    final box = tester.widget<Container>(
      find
          .descendant(
            of: find.byKey(const ValueKey('code-cell-5')),
            matching: find.byType(Container),
          )
          .first,
    );
    final border =
        ((box.decoration! as BoxDecoration).border! as Border).top.color;
    check('рамка ячеек при ошибке / карточка', _worst(border, card), _large);
  });

  testWidgets('пояснение «Сессия закончилась» на карточке', (tester) async {
    await show(
      tester,
      fixture: AuthFixture(),
      afterStart: (cubit) => cubit.sessionExpired(),
    );
    final notice = find.text('Сессия закончилась, введите новый код');
    expect(notice, findsOneWidget);
    final color = tester.widget<Text>(notice).style!.color!;
    check(
      'пояснение жёлтое / карточка',
      _worst(color, _cardOverGradient(tester)),
      _normal,
    );
  });

  test('положительный контроль: расчёт замечает слабый контраст', () {
    final card = [
      Color.alphaBlend(
        BrandColors.loginCard.withValues(alpha: 0.78),
        BrandColors.gradientTop,
      ),
    ];
    // тёмный текст на тёмной карточке не проходит ни один порог
    expect(_worst(const Color(0xFF3A4A52), card), lessThan(_large));
    // белый на белом — единица
    expect(
      wcagContrast(BrandColors.white, BrandColors.white),
      closeTo(1, 1e-9),
    );
    // известное значение: белый на чёрном 21:1
    expect(
      wcagContrast(const Color(0xFFFFFFFF), const Color(0xFF000000)),
      closeTo(21, 1e-9),
    );
    expect(validInput, isNotEmpty);
    expect(enter, isNotNull);
  });
}
