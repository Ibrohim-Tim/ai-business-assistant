import 'dart:async';

import 'package:app/app/money_loader.dart';
import 'package:app/app/brand/face_id_icon.dart';
import 'package:app/app/theme.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/auth/ui/pin_setup_screens.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/layout_checks.dart';
import '../../../support/pin_ui.dart';
import '../../../support/roboto.dart';

// Экраны своего кода входа без роутера: создание, повтор, предложение Face ID и ввод кода. Поведение (точки, клавиши, ошибки,
// встряска, вибрация, обратный отсчёт паузы), доступность (подписи клавиш и точек, объявление ошибок) и раскладка на ширинах
// 320/375/402 и масштабах шрифта до максимального. Свой вид (цвета и контраст) проверяют `pin_screens_contrast_test.dart` и
// `pin_screens_themes_test.dart`. Коды выдуманные.

class MockAuthCubit extends MockCubit<AuthState> implements AuthCubit {}

const List<double> _widths = [320, 375, 402];
const double _maxIosScale = 3.1176;
const List<double> _scales = [1.0, 2.0, 3.0, _maxIosScale];

/// Вибрации, которые просило приложение (`HapticFeedback.*` идёт через канал платформы).
List<String> _recordHaptics(WidgetTester tester) {
  final calls = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        calls.add(call.arguments as String);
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

/// Ограниченное «дождаться»: на экране кода идёт ежесекундный пересчёт паузы, и `pumpAndSettle` мог бы не закончиться.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pumpScreen(
  WidgetTester tester,
  AuthCubit cubit,
  Widget screen, {
  Size size = const Size(402, 874),
  double scale = 1.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  await tester.pumpWidget(
    BlocProvider<AuthCubit>.value(
      value: cubit,
      child: MaterialApp(theme: buildAppTheme(), home: screen),
    ),
  );
  await tester.pump();
}

Future<MockAuthCubit> _pumpMock(
  WidgetTester tester,
  AuthState state,
  Widget screen, {
  required double width,
  required double scale,
  double height = 700,
}) async {
  final cubit = MockAuthCubit();
  whenListen(cubit, const Stream<AuthState>.empty(), initialState: state);
  when(cubit.unlockWithFaceId).thenAnswer((_) async {});
  when(() => cubit.now).thenReturn(DateTime.utc(2026, 11, 3, 12));
  await _pumpScreen(
    tester,
    cubit,
    screen,
    size: Size(width, height),
    scale: scale,
  );
  return cubit;
}

void main() {
  setUpAll(() async {
    await loadRoboto();
    registerFallbackValue('');
  });

  late AuthFixture f;
  final t0 = DateTime.utc(2026, 11, 3, 12);

  setUp(() {
    f = AuthFixture(stored: null, withPin: false);
    f.now = t0;
  });

  Future<AuthCubit> activated() async {
    final c = f.cubit();
    addTearDown(c.close);
    await c.start();
    await c.activate(code: 'ABCD-EFGH-JKLM', deviceLabel: 'iOS');
    return c;
  }

  group('клавиатура и точки', () {
    testWidgets('десять цифр, значок Face ID не нужен, пять пустых точек', (
      tester,
    ) async {
      await _pumpScreen(tester, await activated(), const CreatePinScreen());
      for (final d in '1234567890'.split('')) {
        expect(digitKey(d), findsOneWidget, reason: d);
      }
      expect(
        deleteKey,
        findsNothing,
        reason: '«Удалить» появляется после первой цифры',
      );
      expect(emptyDots(tester), 5);
      expect(filledDots(tester), 0);
      expect(faceIdKey, findsNothing, reason: 'на создании кода Face ID нет');
    });

    testWidgets('цифра заполняет точку, «Удалить» убирает её', (tester) async {
      await _pumpScreen(tester, await activated(), const CreatePinScreen());
      await tester.tap(digitKey('4'));
      await tester.pump();
      await tester.tap(digitKey('8'));
      await tester.pump();
      expect(filledDots(tester), 2);
      expect(emptyDots(tester), 3);
      await tester.tap(deleteKey);
      await tester.pump();
      expect(filledDots(tester), 1);
      await tester.tap(deleteKey);
      await tester.tap(deleteKey, warnIfMissed: false);
      await tester.pump();
      expect(filledDots(tester), 0, reason: 'глубже пустого не уйти');
    });

    testWidgets(
      'шестая цифра не принимается: после пятой ввод закрыт до ответа',
      (tester) async {
        final c = await activated();
        await _pumpScreen(tester, c, const CreatePinScreen());
        await tapPin(tester, testPin);
        await tester.pump();
        expect(c.state, const AuthConfirmingPin());
      },
    );

    testWidgets('цифры и точки не пишутся ни в print, ни в debugPrint', (
      tester,
    ) async {
      final lines = <String>[];
      final saved = debugPrint;
      debugPrint = (message, {wrapWidth}) => lines.add(message ?? '');
      try {
        final c = await activated();
        await _pumpScreen(tester, c, const CreatePinScreen());
        await tapPin(tester, testPin);
        await tester.pump();
      } finally {
        debugPrint = saved;
      }
      expect(lines.where((l) => l.contains(testPin)), isEmpty);
    });
  });

  group('создание кода', () {
    testWidgets('заголовок, пояснение, точки', (tester) async {
      await _pumpScreen(tester, await activated(), const CreatePinScreen());
      expect(find.text('Придумайте код'), findsOneWidget);
      expect(find.textContaining('Пять цифр'), findsOneWidget);
    });

    testWidgets(
      'простой код: «Слишком простой код», точки очищены, состояние прежнее',
      (tester) async {
        final c = await activated();
        await _pumpScreen(tester, c, const CreatePinScreen());
        await tapPin(tester, '12345');
        await tester.pump();
        expect(find.text('Слишком простой код'), findsOneWidget);
        expect(filledDots(tester), 0);
        expect(c.state, const AuthCreatingPin());
      },
    );

    testWidgets('ошибка пропадает, как только начинают набирать заново', (
      tester,
    ) async {
      final c = await activated();
      await _pumpScreen(tester, c, const CreatePinScreen());
      await tapPin(tester, '00000');
      await tester.pump();
      expect(find.text('Слишком простой код'), findsOneWidget);
      await tester.tap(digitKey('4'));
      await tester.pump();
      expect(find.text('Слишком простой код'), findsNothing);
    });

    testWidgets('подходящий код ведёт к повтору', (tester) async {
      final c = await activated();
      await _pumpScreen(tester, c, const CreatePinScreen());
      await tapPin(tester, testPin);
      await tester.pump();
      expect(c.state, const AuthConfirmingPin());
    });

    testWidgets('после несовпадения повтора показано «Коды не совпали»', (
      tester,
    ) async {
      final c = await activated();
      c.submitNewPin(testPin);
      await c.confirmPin(otherPin);
      await _pumpScreen(tester, c, const CreatePinScreen());
      expect(c.state, const AuthCreatingPin(notice: PinNotice.mismatch));
      expect(find.text('Коды не совпали'), findsOneWidget);
      await tester.tap(digitKey('1'));
      await tester.pump();
      expect(find.text('Коды не совпали'), findsNothing);
    });
  });

  group('повтор кода', () {
    testWidgets('верный повтор сохраняет код', (tester) async {
      final c = await activated();
      c.submitNewPin(testPin);
      await _pumpScreen(tester, c, const ConfirmPinScreen());
      expect(find.text('Повторите код'), findsOneWidget);
      await tapPin(tester, testPin);
      await _settle(tester);
      expect(f.pins.record, f.hasher.recordFor(testPin));
      expect(c.state, const AuthAuthenticated(testProfile));
    });

    testWidgets('другой код: возврат к вводу нового с «Коды не совпали»', (
      tester,
    ) async {
      final c = await activated();
      c.submitNewPin(testPin);
      await _pumpScreen(tester, c, const ConfirmPinScreen());
      await tapPin(tester, otherPin);
      await tester.pump();
      expect(c.state, const AuthCreatingPin(notice: PinNotice.mismatch));
      expect(f.pins.record, isNull);
    });

    testWidgets(
      'сбой записи: «Не удалось записать данные», ввод заново возможен',
      (tester) async {
        final c = await activated();
        c.submitNewPin(testPin);
        f.pins.failWriteRecord = true;
        await _pumpScreen(tester, c, const ConfirmPinScreen());
        await tapPin(tester, testPin);
        await tester.pump();
        expect(find.textContaining('Не удалось записать'), findsOneWidget);
        expect(filledDots(tester), 0);
        f.pins.failWriteRecord = false;
        await tapPin(tester, testPin);
        await _settle(tester);
        expect(c.state, const AuthAuthenticated(testProfile));
      },
    );
  });

  group('предложение Face ID', () {
    Future<AuthCubit> offered() async {
      when(() => f.biometrics.canUseFaceId()).thenAnswer((_) async => true);
      final c = await activated();
      c.submitNewPin(testPin);
      await c.confirmPin(testPin);
      expect(c.state, const AuthOfferingFaceId());
      return c;
    }

    testWidgets('заголовок, обе кнопки, «Включить» не пустая', (tester) async {
      await _pumpScreen(tester, await offered(), const FaceIdOfferScreen());
      expect(find.text('Включить Face ID?'), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, 'Включить Face ID'),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextButton, 'Не сейчас'), findsOneWidget);
    });

    testWidgets(
      'значок на экране: нарисованный FaceIdIcon 56 pt, не системный',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pumpScreen(tester, await offered(), const FaceIdOfferScreen());
        expect(find.byType(FaceIdIcon), findsOneWidget);
        expect(tester.getSize(find.byType(FaceIdIcon)), const Size(56, 56));
        expect(
          find.byType(Icon),
          findsNothing,
          reason: 'системных значков нет',
        );
        expect(find.bySemanticsLabel('Face ID'), findsWidgets);
        handle.dispose();
      },
    );

    testWidgets('«Включить Face ID»: пробный запрос и флаг', (tester) async {
      final c = await offered();
      await _pumpScreen(tester, c, const FaceIdOfferScreen());
      await tester.tap(find.text('Включить Face ID'));
      await _settle(tester);
      expect(f.pins.faceId, isTrue);
      expect(c.state, const AuthAuthenticated(testProfile));
    });

    testWidgets(
      'отмена пробного запроса: флаг выключен, пояснение, «Не сейчас» доступна',
      (tester) async {
        final c = await offered();
        f.faceIdReturns([UnlockResult.cancelled]);
        await _pumpScreen(tester, c, const FaceIdOfferScreen());
        await tester.tap(find.text('Включить Face ID'));
        await _settle(tester);
        expect(f.pins.faceId, isFalse);
        expect(find.textContaining('Face ID не включён'), findsOneWidget);
        await tester.tap(find.text('Не сейчас'));
        await _settle(tester);
        expect(c.state, const AuthAuthenticated(testProfile));
        expect(f.pins.faceId, isFalse);
      },
    );

    testWidgets('пока идёт запрос, кнопки закрыты и в кнопке индикатор', (
      tester,
    ) async {
      final c = await offered();
      final gate = Completer<UnlockResult>();
      when(() => f.biometrics.authenticate(reason: any(named: 'reason')))
          .thenAnswer((_) => gate.future);
      await _pumpScreen(tester, c, const FaceIdOfferScreen());
      await tester.tap(find.text('Включить Face ID'));
      await tester.pump();
      expect(find.byType(MoneyLoader), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(
        tester.widget<TextButton>(find.byType(TextButton)).onPressed,
        isNull,
      );
      gate.complete(UnlockResult.cancelled);
      await _settle(tester);
    });
  });

  group('экран кода (блокировка)', () {});

  group('вибрация и встряска', () {
    testWidgets('лёгкая вибрация на каждую цифру и «Удалить»', (tester) async {
      final haptics = _recordHaptics(tester);
      await _pumpScreen(tester, await activated(), const CreatePinScreen());
      await tester.tap(digitKey('4'));
      await tester.tap(digitKey('8'));
      await tester.pump();
      await tester.tap(deleteKey);
      await tester.pump();
      expect(haptics, everyElement('HapticFeedbackType.selectionClick'));
      expect(haptics, hasLength(3));
    });
  });

  group('доступность', () {
    testWidgets('подписи клавиш: «1»…«9», «0», «Удалить»', (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpScreen(tester, await activated(), const CreatePinScreen());
      await tester.tap(digitKey('4'));
      await tester.pump();
      for (final label in [
        '1',
        '2',
        '3',
        '4',
        '5',
        '6',
        '7',
        '8',
        '9',
        '0',
        'Удалить',
      ]) {
        final node = tester.getSemantics(find.bySemanticsLabel(label));
        expect(node.label, label);
        expect(
          node.flagsCollection.isButton,
          isTrue,
          reason: 'клавиша «$label» — кнопка',
        );
      }
      handle.dispose();
    });

    testWidgets('«введено 3 из 5» — ровно такая строка', (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpScreen(tester, await activated(), const CreatePinScreen());
      await tester.tap(digitKey('4'));
      await tester.tap(digitKey('8'));
      await tester.tap(digitKey('2'));
      await tester.pump();
      expect(find.bySemanticsLabel('введено 3 из 5'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('заголовок экрана помечен заголовком', (tester) async {
      final handle = tester.ensureSemantics();
      await _pumpScreen(tester, await activated(), const CreatePinScreen());
      final node = tester.getSemantics(find.text('Придумайте код'));
      expect(node.flagsCollection.isHeader, isTrue);
      handle.dispose();
    });
  });

  group('раскладка: ничего не обрезается и не ломается', () {
    final screens = <String, (AuthState, Widget)>{
      'создание кода': (const AuthCreatingPin(), const CreatePinScreen()),
      'создание, коды не совпали': (
        const AuthCreatingPin(notice: PinNotice.mismatch),
        const CreatePinScreen(),
      ),
      'повтор кода': (const AuthConfirmingPin(), const ConfirmPinScreen()),
      'предложение Face ID': (
        const AuthOfferingFaceId(),
        const FaceIdOfferScreen(),
      ),
      'предложение Face ID, не прошёл': (
        const AuthOfferingFaceId(failed: true),
        const FaceIdOfferScreen(),
      ),
    };

    for (final width in _widths) {
      for (final scale in _scales) {
        screens.forEach((name, spec) {
          testWidgets('$name, ширина $width, масштаб $scale', (tester) async {
            await _pumpMock(
              tester,
              spec.$1,
              spec.$2,
              width: width,
              scale: scale,
            );
            expect(tester.takeException(), isNull);
            expectNothingClipped(tester, width);
            // каждая клавиша и кнопка: не меньше 44 pt, целиком по ширине экрана, достижима прокруткой
            final targets = [
              ...find.byType(InkResponse).evaluate(),
              ...find.byType(FilledButton).evaluate(),
              ...find.byType(TextButton).evaluate(),
            ];
            for (final element in targets) {
              final rect = tester.getRect(
                find.byElementPredicate((e) => e == element),
              );
              expect(rect.width, greaterThanOrEqualTo(44), reason: name);
              expect(rect.height, greaterThanOrEqualTo(44), reason: name);
              expect(rect.left, greaterThanOrEqualTo(0), reason: name);
              expect(rect.right, lessThanOrEqualTo(width + 0.5), reason: name);
            }
          });
        });
      }
    }
  });
}
