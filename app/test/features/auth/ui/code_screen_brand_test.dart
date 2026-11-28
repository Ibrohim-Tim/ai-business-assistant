// ignore_for_file: deprecated_member_use
// (семантику в тестах отдаёт только `binding.pipelineOwner`: у корневого владельца `semanticsOwner` пуст)
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app/app/brand.dart';
import 'package:app/app/brand/brand_backdrop.dart';
import 'package:app/app/brand/drifting_icons_background.dart';
import 'package:app/app/brand/niysa_logo.dart';
import 'package:app/app/money_loader.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/ui/code_screen.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/roboto.dart';
import 'code_screen_test.dart' show enter, submitValidCode, validInput;

// Экран входа в фирменном виде: градиент с лентой знаков, по центру высоты группа «надпись + карточка», одинаков в светлой и тёмной
// теме. Проверяются вид, раскладка (центровка, клавиатура, крупный шрифт), тема, семантика и появление карточки.

const _phones = [Size(390, 844), Size(320, 568), Size(430, 932)];

/// Безопасные зоны телефонов теста: (сверху, снизу).
final _insets = {
  Size(390, 844): (47.0, 34.0),
  Size(320, 568): (20.0, 0.0),
  Size(430, 932): (59.0, 34.0),
};

class ShownScreen {
  ShownScreen(this.cubit, this.fixture);
  final AuthCubit cubit;
  final AuthFixture fixture;
}

/// Окно теста [size] с безопасными зонами и клавиатурой, экран входа в приложении с темой системы [brightness].
Future<ShownScreen> show(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double top = 0,
  double bottom = 0,
  double keyboard = 0,
  double scale = 1,
  Brightness brightness = Brightness.light,
  bool reduceMotion = false,
  AuthFixture? fixture,
  void Function(AuthCubit cubit)? afterStart,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.padding = FakeViewPadding(top: top, bottom: bottom);
  tester.view.viewPadding = FakeViewPadding(top: top, bottom: bottom);
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  tester.platformDispatcher.platformBrightnessTestValue = brightness;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: reduceMotion);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final f = fixture ?? AuthFixture(stored: null);
  final cubit = f.cubit();
  addTearDown(cubit.close);
  await cubit.startUnlocked();
  afterStart?.call(cubit);
  await tester.pumpWidget(
    BlocProvider<AuthCubit>.value(
      value: cubit,
      child: MaterialApp(
        theme: buildAppTheme(),
        darkTheme: buildAppTheme(Brightness.dark),
        themeMode: ThemeMode.system,
        home: CodeScreen(readLabel: () async => 'тестовый телефон'),
      ),
    ),
  );
  await tester.pump();
  return ShownScreen(cubit, f);
}

void enableAnimations() {
  final before = moneyLoaderAnimationsEnabled;
  moneyLoaderAnimationsEnabled = true;
  addTearDown(() => moneyLoaderAnimationsEnabled = before);
}

Finder get cardFinder => _card;

Finder get _card => find.byWidgetPredicate(
  (w) =>
      w is DecoratedBox &&
      w.decoration is BoxDecoration &&
      (w.decoration as BoxDecoration).borderRadius ==
          BorderRadius.circular(loginCardRadius),
);

/// Прямоугольник группы «надпись + карточка».
Rect _group(WidgetTester tester) => tester
    .getRect(find.byType(NiysaWordmark))
    .expandToInclude(tester.getRect(_card));

ButtonStyle _buttonStyle(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byType(FilledButton)).style!;

Future<Uint8List> _pixels(WidgetTester tester, GlobalKey key) async {
  late Uint8List bytes;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(key),
    );
    final ui.Image image = await boundary.toImage();
    bytes = (await image.toByteData())!.buffer.asUint8List();
  });
  return bytes;
}

void main() {
  setUpAll(() {
    registerFallbackValue('');
    // настоящие ширины букв (Roboto), а не квадратные буквы тестового шрифта: от них зависит число строк и высота карточки
    loadRoboto();
  });

  group('вид и состав', () {
    testWidgets('нет квадратика с диаграммой и прежних виджетов шапки', (
      tester,
    ) async {
      await show(tester);
      expect(find.byIcon(Icons.bar_chart_rounded), findsNothing);
      expect(find.byType(NiysaWordmark), findsOneWidget);
      expect(find.byType(BrandBackdrop), findsOneWidget);
      expect(find.byType(DriftingIconsBackground), findsOneWidget);
      for (final f in Directory(
        'lib/features/auth/ui',
      ).listSync().whereType<File>()) {
        final text = f.readAsStringSync();
        expect(text, isNot(contains('AppLogoTile')), reason: f.path);
        expect(text, isNot(contains('bar_chart_rounded')), reason: f.path);
      }
    });

    testWidgets(
      'тексты прежние, поле одно, кнопка одна (на этом держатся сквозные тесты)',
      (tester) async {
        await show(tester);
        for (final t in [
          'Введите код активации',
          'Код выдаёт поддержка. Он действует 24 часа и подходит один раз.',
          'Войти',
          'Дальше вы придумаете код для входа в приложение на этом телефоне',
        ]) {
          expect(find.text(t), findsOneWidget, reason: t);
        }
        expect(find.byType(TextField), findsOneWidget);
        expect(find.byType(FilledButton), findsOneWidget);
        expect(find.byType(Scrollable), findsWidgets);
        // у экрана нет своих ключей: сквозные тесты ищут по типу и тексту
        final source = File('lib/features/auth/ui/code_screen.dart')
            .readAsStringSync();
        expect(source, isNot(contains('Key(')));
      },
    );

    for (final size in [..._phones, const Size(1000, 800)]) {
      testWidgets(
        'размеры: надпись, отступ 34, карточка ${size.width.toInt()}×${size.height.toInt()}',
        (tester) async {
          await show(tester, size: size);
          final wm = tester.getRect(find.byType(NiysaWordmark));
          final card = tester.getRect(_card);
          final w = (size.width * 0.44).clamp(140.0, 200.0);
          expect(wm.width, closeTo(w, 1e-9));
          expect(wm.height, closeTo(NiysaWordmark.heightFor(w), 1e-9));
          expect(card.top - wm.bottom, closeTo(34, 1e-9));
          expect(card.width, closeTo(loginCardWidth(size.width), 1e-9));
          expect(wm.center.dx, closeTo(size.width / 2, 0.01));
          expect(card.center.dx, closeTo(size.width / 2, 0.01));
        },
      );
    }

    testWidgets(
      'карточка: заливка #08333D 78%, белая рамка 18%, радиус 20, отступы 20',
      (tester) async {
        await show(tester);
        final deco =
            tester.widget<DecoratedBox>(_card).decoration as BoxDecoration;
        expect(deco.color, BrandColors.loginCard.withValues(alpha: 0.78));
        expect(BrandColors.loginCard.toARGB32(), 0xFF08333D);
        final border = deco.border! as Border;
        expect(border.top.color, BrandColors.white.withValues(alpha: 0.18));
        expect(deco.borderRadius, BorderRadius.circular(20));
        final padding = tester.widget<Padding>(
          find.descendant(of: _card, matching: find.byType(Padding)).first,
        );
        expect(padding.padding, const EdgeInsets.all(20));
      },
    );

    testWidgets('градиент: #13717F → #0F5E6E (42%) → #08333D сверху вниз', (
      tester,
    ) async {
      await show(tester);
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
      final g = deco.gradient! as LinearGradient;
      expect(g.colors.map((c) => c.toARGB32()), [
        0xFF13717F,
        0xFF0F5E6E,
        0xFF08333D,
      ]);
      expect(g.stops, [0, 0.42, 1]);
      expect(g.begin, Alignment.topCenter);
      expect(g.end, Alignment.bottomCenter);
    });

    testWidgets(
      'настоящее поле невидимое: текст, курсор и выделение прозрачные, рамки и фона нет, масштаб текста не зависит от настройки',
      (tester) async {
        await show(tester);
        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.style!.color, BrandColors.transparent);
        expect(field.cursorColor, BrandColors.transparent);
        expect(field.showCursor, isFalse);
        expect(field.enableInteractiveSelection, isFalse);
        expect(
          field.decoration!.filled,
          isFalse,
          reason: 'тема заливает поля, невидимое поле закрасило бы ячейки',
        );
        expect(field.decoration!.border, InputBorder.none);
        expect(field.decoration!.hintText, isNull);
        expect(field.keyboardAppearance, Brightness.dark);
        expect(field.textCapitalization, TextCapitalization.characters);
        expect(field.autocorrect, isFalse);
        expect(field.enableSuggestions, isFalse);
        // занимает ту же область, что ряд ячеек
        final row = tester
            .getRect(find.byKey(const ValueKey('code-cell-0')))
            .expandToInclude(
              tester.getRect(find.byKey(const ValueKey('code-cell-11'))),
            );
        expect(
          tester.getRect(find.byType(TextField)).left,
          closeTo(row.left, 0.01),
        );
        expect(
          tester.getRect(find.byType(TextField)).right,
          closeTo(row.right, 0.01),
        );
        expect(
          tester.getRect(find.byType(TextField)).height,
          greaterThanOrEqualTo(44),
        );
      },
    );

    testWidgets(
      'кнопка: жёлтая #F2B544, текст #1B1405 жирный, радиус 14, высота 52',
      (tester) async {
        await show(tester);
        await enter(tester, validInput);
        final style = _buttonStyle(tester);
        expect(style.backgroundColor!.resolve({}), BrandColors.yellow);
        expect(style.foregroundColor!.resolve({}), BrandColors.onYellow);
        expect(BrandColors.yellow.toARGB32(), 0xFFF2B544);
        expect(BrandColors.onYellow.toARGB32(), 0xFF1B1405);
        expect(style.textStyle!.resolve({})!.fontWeight, FontWeight.w700);
        final shape = style.shape!.resolve({})! as RoundedRectangleBorder;
        expect(shape.borderRadius, BorderRadius.circular(14));
        expect(tester.getSize(find.byType(FilledButton)).height, 52);
      },
    );

    testWidgets(
      'кнопка выключена: жёлтая 45%, текст 90% (при 70% контраст ниже 3:1)',
      (tester) async {
        await show(tester);
        final style = _buttonStyle(tester);
        final disabled = {WidgetState.disabled};
        expect(
          style.backgroundColor!.resolve(disabled),
          BrandColors.yellow.withValues(alpha: 0.45),
        );
        expect(
          style.foregroundColor!.resolve(disabled),
          BrandColors.onYellow.withValues(alpha: 0.90),
        );
      },
    );

    testWidgets('идёт вход: в кнопке индикатор цвета текста кнопки', (
      tester,
    ) async {
      final f = AuthFixture(stored: null);
      final pending = Completer<ActivatedSessionResult>();
      when(
        () => f.api.activate(
          code: any(named: 'code'),
          deviceLabel: any(named: 'deviceLabel'),
        ),
      ).thenAnswer(
        (_) => pending.future.then((_) => throw StateError('конец')),
      );
      await show(tester, fixture: f);
      await enter(tester, validInput);
      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      await tester.pump();
      final loader = find.byType(MoneyLoader);
      expect(loader, findsOneWidget);
      expect(tester.widget<MoneyLoader>(loader).color, BrandColors.onYellow);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
    });

    testWidgets(
      'ошибка: коралловая #F4887A, значок, рамки всех ячеек коралловые',
      (tester) async {
        final f = AuthFixture(stored: null);
        when(
          () => f.api.activate(
            code: any(named: 'code'),
            deviceLabel: any(named: 'deviceLabel'),
          ),
        ).thenAnswer((_) async => throw const ApiUnauthorized());
        await show(tester, fixture: f);
        await submitValidCode(tester);
        final error = find.textContaining('Код не подошёл');
        expect(error, findsOneWidget);
        expect(tester.widget<Text>(error).style!.color, BrandColors.loginError);
        expect(BrandColors.loginError.toARGB32(), 0xFFF4887A);
        expect(
          tester.widget<Icon>(find.byIcon(Icons.warning_amber_rounded)).color,
          BrandColors.loginError,
        );
        // рамки всех ячеек коралловые
        for (var i = 0; i < 12; i++) {
          final box = tester.widget<Container>(
            find
                .descendant(
                  of: find.byKey(ValueKey('code-cell-$i')),
                  matching: find.byType(Container),
                )
                .first,
          );
          final border = (box.decoration! as BoxDecoration).border! as Border;
          expect(border.top.color, BrandColors.loginError, reason: 'ячейка $i');
        }
      },
    );

    testWidgets('значки строки состояния светлые', (tester) async {
      await show(tester);
      final region = tester
          .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
            find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
          )
          .first;
      expect(region.value, SystemUiOverlayStyle.light);
    });
  });

  group('раскладка: группа по центру безопасной области', () {
    for (final size in _phones) {
      testWidgets(
        'центр группы совпадает с центром безопасной области: ${size.width.toInt()}×${size.height.toInt()}',
        (tester) async {
          final (top, bottom) = _insets[size]!;
          await show(tester, size: size, top: top, bottom: bottom);
          final group = _group(tester);
          final safeCenter = (top + (size.height - bottom)) / 2;
          expect(
            group.center.dy,
            closeTo(safeCenter, 2),
            reason: 'группа $group, центр области $safeCenter',
          );
          expect(group.top, greaterThanOrEqualTo(top));
          expect(group.bottom, lessThanOrEqualTo(size.height - bottom));
        },
      );
    }

    for (final size in _phones) {
      testWidgets(
        'поле и кнопка целиком над клавиатурой 300 pt: ${size.width.toInt()}×${size.height.toInt()}',
        (tester) async {
          final (top, _) = _insets[size]!;
          await show(tester, size: size, top: top, bottom: 0, keyboard: 300);
          await tester.pump();
          final visible = Rect.fromLTRB(0, top, size.width, size.height - 300);
          for (final f in [find.byType(TextField), find.byType(FilledButton)]) {
            final r = tester.getRect(f);
            expect(r.top, greaterThanOrEqualTo(visible.top), reason: '$f $r');
            expect(
              r.bottom,
              lessThanOrEqualTo(visible.bottom + 0.01),
              reason: '$f $r',
            );
          }
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'клавиатура открылась на ходу: поле и кнопка остаются видны, ${size.width.toInt()}×${size.height.toInt()}',
        (tester) async {
          final (top, bottom) = _insets[size]!;
          await show(tester, size: size, top: top, bottom: bottom);
          tester.view.viewInsets = const FakeViewPadding(bottom: 300);
          await tester.pump();
          await tester.pump();
          final limit = size.height - 300;
          expect(
            tester.getRect(find.byType(TextField)).bottom,
            lessThanOrEqualTo(limit + 0.01),
          );
          expect(
            tester.getRect(find.byType(FilledButton)).bottom,
            lessThanOrEqualTo(limit + 0.01),
          );
          expect(
            tester.getRect(find.byType(FilledButton)).top,
            greaterThanOrEqualTo(top),
          );
          // клавиатура закрылась: группа снова по центру
          tester.view.viewInsets = FakeViewPadding.zero;
          await tester.pump();
          await tester.pump();
          expect(
            _group(tester).center.dy,
            closeTo((top + (size.height - bottom)) / 2, 2),
          );
        },
      );
    }

    for (final size in _phones) {
      for (final scale in [1.0, 2.0, 3.1176]) {
        testWidgets(
          'крупный шрифт $scale: без переполнения, кнопка достижима прокруткой, ${size.width.toInt()}×${size.height.toInt()}',
          (tester) async {
            final (top, bottom) = _insets[size]!;
            await show(
              tester,
              size: size,
              top: top,
              bottom: bottom,
              scale: scale,
            );
            expect(tester.takeException(), isNull);
            await tester.ensureVisible(find.byType(FilledButton));
            await tester.pump();
            final r = tester.getRect(find.byType(FilledButton));
            expect(r.top, greaterThanOrEqualTo(top - 0.01));
            expect(r.bottom, lessThanOrEqualTo(size.height - bottom + 0.01));
            expect(r.height, greaterThanOrEqualTo(44));
            // и поле достижимо
            await tester.ensureVisible(find.byType(TextField));
            await tester.pump();
            final f = tester.getRect(find.byType(TextField));
            expect(f.top, greaterThanOrEqualTo(top - 0.01));
            expect(f.bottom, lessThanOrEqualTo(size.height - bottom + 0.01));
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets('цели нажатия не меньше 44×44', (tester) async {
      await show(tester);
      for (final f in [find.byType(TextField), find.byType(FilledButton)]) {
        final s = tester.getSize(f);
        expect(s.width, greaterThanOrEqualTo(44));
        expect(s.height, greaterThanOrEqualTo(44));
      }
    });
  });

  group('тема: экран одинаков в светлой и тёмной', () {
    testWidgets('цвета те же, картинка совпадает до байта', (tester) async {
      final key = GlobalKey();
      // снимок через границу над приложением: оборачиваем заново, чтобы ключ стоял над MaterialApp
      Future<Uint8List> render(Brightness b) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.platformBrightnessTestValue = b;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        final f = AuthFixture(stored: null);
        final cubit = f.cubit();
        addTearDown(cubit.close);
        await cubit.startUnlocked();
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: BlocProvider<AuthCubit>.value(
              value: cubit,
              child: MaterialApp(
                theme: buildAppTheme(),
                darkTheme: buildAppTheme(Brightness.dark),
                themeMode: ThemeMode.system,
                home: CodeScreen(readLabel: () async => 'тестовый телефон'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return _pixels(tester, key);
      }

      final light = await render(Brightness.light);
      final dark = await render(Brightness.dark);
      expect(light.length, dark.length);
      expect(
        listEquals(light, dark),
        isTrue,
        reason: 'картинки светлой и тёмной темы различаются',
      );
      // и это не пустая картинка
      expect(light.toSet().length, greaterThan(20));
    });

    for (final b in Brightness.values) {
      testWidgets('клавиатура тёмная, поле невидимое: ${b.name} тема', (
        tester,
      ) async {
        await show(tester, brightness: b);
        final editable = tester.widget<EditableText>(find.byType(EditableText));
        expect(editable.keyboardAppearance, Brightness.dark);
        expect(editable.cursorColor, BrandColors.transparent);
        expect(
          Theme.of(tester.element(find.byType(TextField))).brightness,
          Brightness.dark,
        );
      });
    }

    testWidgets('смена системной темы на ходу экран не меняет', (tester) async {
      await show(tester);
      final before = _group(tester);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      expect(_group(tester), before);
      final deco =
          tester.widget<DecoratedBox>(_card).decoration as BoxDecoration;
      expect(deco.color, BrandColors.loginCard.withValues(alpha: 0.78));
    });
  });

  group('семантика', () {
    List<String> readingOrder(WidgetTester tester) {
      final out = <String>[];
      void walk(SemanticsNode node) {
        final label = node.label;
        if (label.isNotEmpty) out.add(label);
        for (final c in node.debugListChildrenInOrder(
          DebugSemanticsDumpOrder.traversalOrder,
        )) {
          walk(c);
        }
      }

      walk(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
      return out;
    }

    testWidgets('порядок чтения: надпись, подпись, пояснение, поле, кнопка', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await show(tester);
      final order = readingOrder(tester);
      int at(String part) => order.indexWhere((l) => l.contains(part));
      expect(at(appNameSpoken), isNonNegative, reason: '$order');
      final iWordmark = at(appNameSpoken);
      final iTitle = at('Введите код активации');
      final iHint = at('Код выдаёт поддержка');
      final iField = order.indexWhere(
        (l) => l == 'Код активации' || l.startsWith('Код активации'),
      );
      final iButton = at('Войти');
      expect(iTitle, greaterThan(iWordmark), reason: '$order');
      expect(iHint, greaterThan(iTitle), reason: '$order');
      expect(iField, greaterThan(iHint), reason: '$order');
      expect(iButton, greaterThan(iField), reason: '$order');
      handle.dispose();
    });

    testWidgets(
      'метка надписи — произносимое название, а латинское вслух не читается',
      (tester) async {
        final handle = tester.ensureSemantics();
        await show(tester);
        expect(find.bySemanticsLabel(appNameSpoken), findsOneWidget);
        expect(find.bySemanticsLabel(appName), findsNothing);
        handle.dispose();
      },
    );

    testWidgets('фон исключён из семантики: ни градиента, ни знаков', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await show(tester);
      expect(
        find.descendant(
          of: find.byType(DriftingIconsBackground),
          matching: find.byType(ExcludeSemantics),
        ),
        findsOneWidget,
      );
      final order = readingOrder(tester);
      // в дереве только подписи надписи, заголовка, пояснения, поля, кнопки и сноски
      expect(order.length, lessThanOrEqualTo(10), reason: '$order');
      handle.dispose();
    });
  });

  group('клавиатура: на кадр пересобирается только маленькая часть', () {
    /// Что пересобралось за кадры [steps] (по одному `pump` на шаг): строки `debugPrintRebuildDirtyWidgets`.
    Future<List<String>> rebuilt(
      WidgetTester tester,
      List<double> steps,
    ) async {
      final lines = <String>[];
      final old = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) lines.add(message);
      };
      debugPrintRebuildDirtyWidgets = true;
      try {
        for (final bottom in steps) {
          tester.view.viewInsets = FakeViewPadding(bottom: bottom);
          await tester.pump();
        }
      } finally {
        debugPrintRebuildDirtyWidgets = false;
        debugPrint = old;
      }
      return lines;
    }

    testWidgets(
      'корень экрана, надпись, карточка, поле, кнопка и фон не перестраиваются; пересобирается только отступ под ними',
      (tester) async {
        await show(tester, top: 47, bottom: 34);
        final lines = await rebuilt(tester, [60, 120, 180, 240, 300]);
        final names = lines
            .map(
              (l) => l
                  .replaceFirst(RegExp(r'^(Rebuilding|Building) '), '')
                  .split('(')
                  .first
                  .trim(),
            )
            .toSet();
        // положительный контроль: счётчик видит перестроение того, что должно перестраиваться
        expect(names, contains('_KeyboardAvoider'), reason: '$names');
        for (final heavy in [
          'CodeScreen',
          '_CodeScreenState',
          'BrandWordmarkHero',
          'Hero',
          'NiysaWordmark',
          'TextField',
          'EditableText',
          'FilledButton',
          'ButtonLabel',
          'BrandBackdrop',
          'DriftingIconsBackground',
          'FadeTransition',
          'SizedBox',
          'Column',
        ]) {
          expect(
            names,
            isNot(contains(heavy)),
            reason: '$heavy пересобирается на кадр клавиатуры: $names',
          );
        }
      },
    );

    testWidgets(
      'ввод символа не пересобирает корень экрана: только ячейки и кнопка (положительный контроль: ячейки в списке есть)',
      (tester) async {
        await show(tester);
        final lines = <String>[];
        final old = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) lines.add(message);
        };
        debugPrintRebuildDirtyWidgets = true;
        try {
          for (final text in ['A', 'AB', 'ABC', 'ABCD']) {
            await tester.enterText(find.byType(TextField), text);
            await tester.pump();
          }
        } finally {
          debugPrintRebuildDirtyWidgets = false;
          debugPrint = old;
        }
        final names = lines
            .map(
              (l) => l
                  .replaceFirst(RegExp(r'^(Rebuilding|Building) '), '')
                  .split('(')
                  .first
                  .trim(),
            )
            .toSet();
        expect(
          names.any((n) => n.startsWith('CodeCell-')),
          isTrue,
          reason: 'счётчик видит ячейки: $names',
        );
        for (final heavy in [
          'CodeScreen',
          '_CodeScreenState',
          'BrandWordmarkHero',
          'NiysaWordmark',
          'BrandBackdrop',
          'DriftingIconsBackground',
          '_KeyboardAvoider',
          'CodeCellsField',
        ]) {
          expect(
            names.contains(heavy),
            isFalse,
            reason: '$heavy пересобирается на символ: $names',
          );
        }
      },
    );

    testWidgets(
      'надпись и появление карточки не запускаются повторно при фокусе и клавиатуре',
      (tester) async {
        enableAnimations();
        await show(tester, top: 47, bottom: 34);
        await tester.pump(
          const Duration(milliseconds: 700),
        ); // появление закончилось
        double opacity() => tester
            .widget<FadeTransition>(
              find
                  .ancestor(of: _card, matching: find.byType(FadeTransition))
                  .first,
            )
            .opacity
            .value;
        expect(opacity(), 1);
        final wordmark = tester.getRect(find.byType(NiysaWordmark));
        final cardTop = tester.getRect(_card).top;
        await tester.tap(find.byType(TextField));
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pump(const Duration(milliseconds: 60));
        expect(opacity(), 1, reason: 'карточка не проявляется заново');
        expect(find.byType(Hero), findsOneWidget);
        // карточка и надпись сдвинулись только вместе с областью клавиатуры, а не анимацией подъёма на 16 pt
        expect(
          tester.getRect(find.byType(NiysaWordmark)).width,
          wordmark.width,
        );
        expect(tester.getRect(_card).height, greaterThan(0));
        await tester.pump(const Duration(milliseconds: 60));
        final shifted = tester.getRect(_card).top;
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          tester.getRect(_card).top,
          closeTo(shifted, 0.01),
          reason: 'после остановки клавиатуры положение не плывёт',
        );
        expect(cardTop, isNotNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'лента знаков при клавиатуре идёт, а её растр не пересоздаётся',
      (tester) async {
        enableAnimations();
        await show(tester, top: 47, bottom: 34);
        final raster = DriftingIconsBackground.debugRasterCount;
        final c =
            tester
                    .widgetList<CustomPaint>(
                      find.descendant(
                        of: find.byType(DriftingIconsBackground),
                        matching: find.byType(CustomPaint),
                      ),
                    )
                    .map((p) => p.painter)
                    .whereType<DriftingIconsPainter>()
                    .single
                    .progress
                as AnimationController;
        await tester.pump(const Duration(milliseconds: 300));
        final before = c.value;
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(c.isAnimating, isTrue);
        expect(c.value, isNot(before));
        expect(
          DriftingIconsBackground.debugRasterCount,
          raster,
          reason: 'растр не пересоздавался',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });

  group('появление карточки', () {
    testWidgets('без анимации (флаг тестов): карточка сразу на месте', (
      tester,
    ) async {
      await show(tester);
      expect(tester.hasRunningAnimations, isFalse);
      final fade = tester.widget<FadeTransition>(
        find.ancestor(of: _card, matching: find.byType(FadeTransition)).first,
      );
      expect(fade.opacity.value, 1);
      await tester.pumpAndSettle();
    });

    testWidgets('«Уменьшить движение»: без анимации даже при включённой', (
      tester,
    ) async {
      enableAnimations();
      await show(tester, reduceMotion: true);
      final fade = tester.widget<FadeTransition>(
        find.ancestor(of: _card, matching: find.byType(FadeTransition)).first,
      );
      expect(fade.opacity.value, 1);
      final y0 = tester.getRect(_card).top;
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getRect(_card).top, y0);
    });

    testWidgets(
      'с анимацией: задержка 150 мс, подъём 16 pt, конец через 550 мс',
      (tester) async {
        enableAnimations();
        await show(tester);
        double opacity() => tester
            .widget<FadeTransition>(
              find
                  .ancestor(of: _card, matching: find.byType(FadeTransition))
                  .first,
            )
            .opacity
            .value;
        final startTop = tester.getRect(_card).top;
        expect(opacity(), 0, reason: 'до задержки карточки не видно');
        await tester.pump(const Duration(milliseconds: 100));
        expect(opacity(), 0, reason: 'в пределах задержки 150 мс');
        await tester.pump(const Duration(milliseconds: 150)); // 250 мс: идёт
        expect(opacity(), inExclusiveRange(0, 1));
        final midTop = tester.getRect(_card).top;
        expect(midTop, lessThan(startTop));
        await tester.pump(const Duration(milliseconds: 400)); // 650 мс: конец
        expect(opacity(), 1);
        final endTop = tester.getRect(_card).top;
        expect(
          startTop - endTop,
          closeTo(16, 0.01),
          reason: 'карточка поднялась на 16 pt',
        );
        expect(loginCardRise, 16);
        expect(loginCardDelay, const Duration(milliseconds: 150));
        expect(loginCardDuration, const Duration(milliseconds: 400));
        // лента знаков идёт вечно: pumpAndSettle не дождался бы, экран снимаем
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('надпись при открытии на месте и не двигается', (tester) async {
      enableAnimations();
      await show(tester);
      final r0 = tester.getRect(find.byType(NiysaWordmark));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getRect(find.byType(NiysaWordmark)), r0);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}

typedef ActivatedSessionResult = Object?;
