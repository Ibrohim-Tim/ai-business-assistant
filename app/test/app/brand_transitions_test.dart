import 'package:app/app/app.dart';
import 'package:app/app/brand/niysa_letters.dart';
import 'package:app/app/brand/niysa_logo.dart';
import 'package:app/app/brand_transitions.dart';
import 'package:app/app/money_loader.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/ui/code_screen.dart';
import 'package:app/features/auth/ui/pin_setup_screens.dart';
import 'package:app/features/auth/ui/splash_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/auth/ui/code_screen_test.dart' show submitValidCode;
import '../support/auth_fixture.dart';
import '../support/charts_fixture.dart';
import '../support/clock_fixture.dart';
import '../support/deadlines_fixture.dart';
import '../support/overview_fixture.dart';
import '../support/pin_ui.dart';
import '../support/roboto.dart';

// Переходы: заставка → вход (фон перетекает в градиент, надпись летит общим элементом 500 мс, easeInOutCubic), заставка → «Обзор»
// (кросс-фейд 300 мс), вход → «Обзор» после активации (кросс-фейд 350 мс, без сдвига). При «Уменьшить движение» и при выключенном
// флаге анимаций тестов смена мгновенная. С включёнными анимациями лента знаков идёт вечно, поэтому pumpAndSettle не используется:
// время двигается явными pump.

const _size = Size(390, 844);

/// Надпись на экране: на заставке по буквам, на входе целиком (общий элемент Hero меняет одну на другую).
final Finder _wordmarkFinder = find.byWidgetPredicate(
  (w) => w is NiysaWordmark || w is NiysaLetters,
);

void _enableAnimations() {
  final before = moneyLoaderAnimationsEnabled;
  moneyLoaderAnimationsEnabled = true;
  addTearDown(() => moneyLoaderAnimationsEnabled = before);
}

Future<AuthCubit> _start(
  WidgetTester tester,
  AuthFixture f, {
  bool reduceMotion = false,
}) async {
  tester.view.physicalSize = _size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: reduceMotion);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final cubit = f.cubit();
  addTearDown(cubit.close);
  await tester.pumpWidget(
    AssistantApp(
      auth: cubit,
      overview: OverviewFixture().api,
      deadlines: DeadlinesFixture().api,
      charts: ChartsFixture().api,
      clock: testClock,
      readLabel: () async => 'тестовый телефон',
    ),
  );
  await tester.pump();
  return cubit;
}

Rect _wordmark(WidgetTester tester) => tester.getRect(_wordmarkFinder);

/// Начало перехода: ждёт, пока новый маршрут попадёт в дерево (маршрутизатор разбирает смену состояния не за один кадр); время
/// перехода отсчитывается от этого момента с точностью до пары миллисекунд.
Future<void> _begin(WidgetTester tester, Finder arrived) async {
  for (var i = 0; i < 3000 && arrived.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 1));
  }
  expect(arrived, findsOneWidget, reason: 'новый маршрут не появился');
}

Future<void> _ms(WidgetTester tester, int ms) =>
    tester.pump(Duration(milliseconds: ms));

/// Прозрачность страницы с содержимым [of] (ближайший к нему кросс-фейд маршрута).
double _pageOpacity(WidgetTester tester, Finder of) {
  // без проявления «Обзора» под приветствием (`welcome-content-fade` хозяина приветствия): это не переход маршрута
  final fades = find.ancestor(
    of: of,
    matching: find.byWidgetPredicate(
      (w) => w is FadeTransition && w.key != const Key('welcome-content-fade'),
    ),
  );
  return tester.widget<FadeTransition>(fades.first).opacity.value;
}

Future<void> _end(WidgetTester tester) =>
    tester.pumpWidget(const SizedBox.shrink());

void main() {
  setUpAll(loadRoboto);

  group('заставка → вход', () {
    testWidgets(
      'надпись одна во всё время перехода, летит с центра на своё место за 500 мс',
      (tester) async {
        _enableAnimations();
        final cubit = await _start(tester, AuthFixture(stored: null));
        // заставка: надпись 220 pt по центру экрана
        expect(find.byType(SplashScreen), findsOneWidget);
        expect(_wordmarkFinder, findsOneWidget);
        final from = _wordmark(tester);
        expect(from.width, 220);
        expect(from.center.dx, closeTo(_size.width / 2, 0.01));
        expect(from.center.dy, closeTo(_size.height / 2, 0.01));

        await cubit.start(); // нужен код → вход
        await _begin(tester, find.byType(CodeScreen));
        expect(
          find.byType(CodeScreen),
          findsOneWidget,
          reason: 'вход уже в дереве',
        );
        expect(
          find.byType(SplashScreen),
          findsOneWidget,
          reason: 'заставка под ним, пока идёт переход',
        );

        final widths = <int, double>{};
        for (final t in [100, 100, 100, 100, 100]) {
          await _ms(tester, t);
          expect(
            _wordmarkFinder,
            findsOneWidget,
            reason: 'во время полёта надпись одна, не две',
          );
          widths[t] = _wordmark(tester).width;
        }
        // после 500 мс: заставки нет, надпись на конечном месте
        await _ms(tester, 50);
        expect(find.byType(SplashScreen), findsNothing);
        expect(_wordmarkFinder, findsOneWidget);
        final to = _wordmark(tester);
        final target = (_size.width * 0.44).clamp(140.0, 200.0);
        expect(to.width, closeTo(target, 0.01));
        expect(to.width, lessThan(from.width), reason: 'надпись уменьшилась');
        expect(
          to.center.dy,
          lessThan(from.center.dy),
          reason: 'и поднялась над карточкой',
        );
        await _end(tester);
      },
    );

    testWidgets(
      'размер меняется по easeInOutCubic: четверть времени даёт 6,25% пути, половина 50%',
      (tester) async {
        _enableAnimations();
        final cubit = await _start(tester, AuthFixture(stored: null));
        final from = _wordmark(tester).width;
        await cubit.start();
        await _begin(tester, find.byType(CodeScreen));
        // конечная ширина: лежит в приложении входа (44% ширины экрана)
        final end = (_size.width * 0.44).clamp(140.0, 200.0);
        double fraction() => (from - _wordmark(tester).width) / (from - end);
        await _ms(tester, 124); // ~125 мс от начала перехода
        expect(
          fraction(),
          closeTo(Curves.easeInOutCubic.transform(125 / 500), 0.02),
        );
        await _ms(tester, 125); // ~250 мс
        expect(fraction(), closeTo(0.5, 0.02));
        await _ms(tester, 125); // ~375 мс
        expect(
          fraction(),
          closeTo(Curves.easeInOutCubic.transform(375 / 500), 0.02),
        );
        await _ms(tester, 150);
        await _end(tester);
      },
    );

    testWidgets(
      'фон входа проявляется поверх сплошного бирюзового заставки, а не вспыхивает',
      (tester) async {
        _enableAnimations();
        final cubit = await _start(tester, AuthFixture(stored: null));
        await cubit.start();
        await _begin(tester, find.byType(CodeScreen));
        final first = _pageOpacity(tester, find.byType(CodeScreen));
        expect(first, lessThan(0.05), reason: 'вход только начал проявляться');
        await _ms(tester, 250);
        expect(
          _pageOpacity(tester, find.byType(CodeScreen)),
          closeTo(0.5, 0.05),
        );
        await _ms(tester, 260);
        expect(_pageOpacity(tester, find.byType(CodeScreen)), 1);
        expect(splashToLoginTransition, const Duration(milliseconds: 500));
        await _end(tester);
      },
    );

    testWidgets('«Уменьшить движение»: смена мгновенная, заставки сразу нет', (
      tester,
    ) async {
      _enableAnimations();
      final cubit = await _start(
        tester,
        AuthFixture(stored: null),
        reduceMotion: true,
      );
      await cubit.start();
      await tester.pump();
      await tester.pump();
      expect(find.byType(CodeScreen), findsOneWidget);
      expect(find.byType(SplashScreen), findsNothing);
      expect(_wordmarkFinder, findsOneWidget);
      await _end(tester);
    });

    testWidgets(
      'флаг тестов выключает анимацию: мгновенно и pumpAndSettle не висит',
      (tester) async {
        expect(moneyLoaderAnimationsEnabled, isFalse);
        final cubit = await _start(tester, AuthFixture(stored: null));
        await cubit.start();
        // мгновенно: как только вход появился, заставки уже нет (при настоящем переходе она оставалась бы под ним 500 мс)
        await _begin(tester, find.byType(CodeScreen));
        await tester.pump();
        expect(find.byType(SplashScreen), findsNothing);
        await tester.pumpAndSettle();
        expect(find.byType(CodeScreen), findsOneWidget);
        expect(_wordmarkFinder, findsOneWidget);
      },
    );
  });

  group('длительности', () {
    test('в одном месте и как в задании', () {
      expect(splashToLoginTransition, const Duration(milliseconds: 500));
      expect(splashToHomeTransition, const Duration(milliseconds: 300));
    });
  });
}

/// Первый вход после кода активации: придумать код [testPin] и повторить его (экраны сменяют друг друга затуханием; Face ID в
/// телефоне нет). На выходе идёт загрузка профиля, последний экран входа (повтор кода) остаётся на месте.
Future<void> setUpPinViaUi(WidgetTester tester) async {
  await _begin(tester, find.byType(CreatePinScreen));
  await tester.pump(const Duration(milliseconds: 400));
  await tapPin(tester, testPin);
  await _begin(tester, find.byType(ConfirmPinScreen));
  await tester.pump(const Duration(milliseconds: 400));
  await tapPin(tester, testPin);
  await tester.pump();
}

/// Вводит код и нажимает «Войти», не дожидаясь конца анимаций (с ними лента знаков идёт вечно).
Future<void> submitValidCodeNoSettle(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField), 'abcd efgh jklm');
  await tester.pump();
  await tester.tap(find.byType(FilledButton));
  // отправка и ответ мока идут через микрозадачи
  await tester.pump();
}

// подавляем предупреждение об неиспользуемом импорте общего помощника (он нужен другим тестам этого набора)
// ignore: unused_element
final _unused = submitValidCode;
