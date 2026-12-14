import 'package:app/features/settings/bloc/settings_cubit.dart';

import 'dart:ui' show SemanticsAction, Tristate;

import 'package:app/app/app.dart';
import 'package:app/app/router.dart';
import 'package:app/features/money/data/money_api.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/stores/data/stores_api.dart';
import 'package:app/features/messages/data/messages_api.dart';
import 'package:app/features/tax/data/tax_api.dart';
import 'package:app/app/shell.dart';
import 'package:app/app/theme.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/core/notifications/reminder_scheduler.dart';
import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:app/core/time/app_clock.dart';

import '../../integration_test/support/nav_contrast.dart';
import '../support/clock_fixture.dart';

import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../support/auth_fixture.dart';
import '../support/charts_fixture.dart';
import '../support/chat_fixture.dart';
import '../support/control_fixture.dart';
import '../support/expenses_fixture.dart';
import '../support/deadlines_fixture.dart';
import '../support/overview_fixture.dart';
import '../support/debts_fixture.dart';
import '../support/reminder_messages_fixture.dart';
import '../support/roboto.dart';
import '../support/settings_fixture.dart';
import '../support/pin_ui.dart';

// Оболочка с нижней навигацией: вкладки Обзор · Графики · ИИ · Сроки · Ещё, сохранение состояния вкладок, вид по макету,
// семантика, подписи при крупном шрифте, центральная выделенная вкладка «ИИ».

const double maxIosScale = 3.1176;

class Harness {
  Harness(this.auth, this.overview, this.deadlines);

  final AuthCubit auth;
  final OverviewFixture overview;
  final DeadlinesFixture deadlines;
}

Future<Harness> pumpShell(
  WidgetTester tester, {
  Size size = const Size(402, 874),
  double textScale = 1.0,
  double devicePixelRatio = 1,
  FakeViewPadding insets = FakeViewPadding.zero,
  AuthFixture? authFixture,
  OverviewFixture? overview,
  DeadlinesFixture? deadlines,
  ChartsFixture? charts,
  ChatFixture? chat,
  ExpensesFixture? expenses,
  ControlFixture? control,
  SettingsFixture? settingsFixture,
  DebtsFixture? debts,
  MoneyApi? money,
  TaxApi? tax,
  MessagesApi? messages,
  StoresApi? stores,
  StoreScope? storeScope,
  StoreFilterStore? storeFilter,
  ReminderScheduler? reminders,
  AppClock? clock,
  SettingsCubit? settings,
}) async {
  // размер и вставки заданы ДО первого кадра: после него проверки попадания и контраста дают ложные результаты
  tester.view.physicalSize = size * devicePixelRatio;
  tester.view.devicePixelRatio = devicePixelRatio;
  tester.view.padding = insets;
  tester.view.viewPadding = insets;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final f = authFixture ?? AuthFixture();
  final auth = f.cubit();
  addTearDown(auth.close);
  final o = overview ?? OverviewFixture();
  final d = deadlines ?? DeadlinesFixture();
  await tester.pumpWidget(
    AssistantApp(
      auth: auth,
      overview: o.api,
      deadlines: d.api,
      charts: (charts ?? ChartsFixture()).api,
      chat: chat?.api,
      expenses: expenses?.api,
      control: control?.api,
      settingsApi: settingsFixture?.api,
      debts: debts?.api,
      money: money,
      tax: tax,
      messages: messages ?? ReminderMessagesFixture(d).api,
      stores: stores,
      storeScope: storeScope,
      storeFilter: storeFilter,
      reminders: reminders ?? const NoReminderScheduler(),
      settings: settings,
      clock: clock ?? testClock,
    ),
  );
  await auth.start();
  await tester.pumpAndSettle();
  return Harness(auth, o, d);
}

Finder nav(String label) => find.byKey(Key('nav-$label'));

/// Подписи вкладок: по узлу на каждую из пяти вкладок, у каждой цвет и контраст не ниже 4,5:1 расчётом (`integration_test/support/nav_contrast.dart`).
/// Нужна включённая семантика.
void _expectNavLabelContrast(WidgetTester tester) {
  final r = checkNavLabelContrast(tester);
  expect(r.problems, isEmpty);
  expect(r.tabs, 5);
  expect(r.ratios.keys, ['Обзор', 'Графики', 'ИИ', 'Сроки', 'Ещё']);
}

Future<void> openTab(WidgetTester tester, String label) async {
  await tester.tap(nav(label));
  await tester.pumpAndSettle();
}

bool isSelected(WidgetTester tester, String label) =>
    tester
        .getSemantics(nav(label))
        .getSemanticsData()
        .flagsCollection
        .isSelected ==
    Tristate.isTrue;

void main() {
  setUpAll(loadRoboto);

  group('вкладки и переключение', () {
    testWidgets(
      'после входа пять вкладок в порядке Обзор · Графики · ИИ · Сроки · Ещё, открыт «Обзор»',
      (tester) async {
        await pumpShell(tester);
        expect(find.byType(AppNavBar), findsOneWidget);
        final x = [
          for (final l in ['Обзор', 'Графики', 'ИИ', 'Сроки', 'Ещё'])
            tester.getCenter(nav(l)).dx,
        ];
        for (var i = 0; i < x.length - 1; i++) {
          expect(x[i], lessThan(x[i + 1]), reason: 'вкладка $i левее $i+1');
        }
        // «ИИ» ровно по центру панели
        expect(x[2], closeTo(402 / 2, 0.5));
        expect(find.text('Главное сегодня'), findsOneWidget);
      },
    );

    testWidgets('тап по вкладке открывает её экран', (tester) async {
      await pumpShell(tester);
      await openTab(tester, 'Сроки');
      expect(find.text('Ближайшие сроки из вашего списка'), findsOneWidget);
      expect(
        find.text('Главное сегодня'),
        findsNothing,
      ); // экран «Обзора» скрыт (не виден)
      await openTab(tester, 'Ещё');
      expect(find.byKey(const Key('logout')), findsOneWidget);
    });

    testWidgets('«Сроки» грузятся при первом открытии, а не при входе', (
      tester,
    ) async {
      final h = await pumpShell(tester);
      verifyNever(h.deadlines.api.deadlines);
      await openTab(tester, 'Сроки');
      expect(h.deadlines.calls, 1);
    });

    testWidgets(
      'состояние вкладок сохраняется: возврат не перезагружает данные',
      (tester) async {
        final h = await pumpShell(tester);
        expect(h.overview.insightCalls, 1);
        expect(h.overview.balanceCalls, 1);
        expect(h.overview.highlightsCalls, 1);
        await openTab(tester, 'Сроки');
        await openTab(tester, 'Ещё');
        await openTab(tester, 'Обзор');
        await openTab(tester, 'Сроки');
        // после первой загрузки («Обзор» открыт при входе) новых обращений к серверу нет
        verifyNoMoreInteractions(h.overview.api);
        expect(
          h.deadlines.calls,
          1,
          reason: '«Сроки» не должны загружаться заново',
        );
        expect(find.text('Платежи контрагентам'), findsOneWidget);
      },
    );

    testWidgets('прокрутка вкладки сохраняется при возврате', (tester) async {
      final h = await pumpShell(
        tester,
        size: const Size(402, 500),
        deadlines: DeadlinesFixture(),
        overview: OverviewFixture(
          insight: card(
            others: [for (var i = 0; i < 12; i++) 'Остальной флаг $i.'],
          ),
        ),
      );
      expect(h.overview.insightCalls, 1);
      await tester.drag(find.byType(ListView).first, const Offset(0, -300));
      await tester.pumpAndSettle();
      final before = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .pixels;
      expect(before, greaterThan(100));
      await openTab(tester, 'Ещё');
      await openTab(tester, 'Обзор');
      final after = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .pixels;
      expect(after, before);
    });

    testWidgets(
      'повторный тап по текущей вкладке не ломает экран и не создаёт запросов',
      (tester) async {
        final h = await pumpShell(tester);
        await openTab(tester, 'Обзор');
        await openTab(tester, 'Обзор');
        expect(find.text('Главное сегодня'), findsOneWidget);
        expect(h.overview.insightCalls, 1);
      },
    );
  });

  group('маршруты', () {
    testWidgets('вошедший может быть на любой из пяти вкладок по пути', (
      tester,
    ) async {
      await pumpShell(tester);
      final router = GoRouter.of(tester.element(find.byType(AppNavBar)));
      for (final path in tabPaths) {
        router.go(path);
        await tester.pumpAndSettle();
        expect(router.state.matchedLocation, path);
        expect(find.byType(AppNavBar), findsOneWidget);
      }
    });

    testWidgets('неизвестный путь у вошедшего ведёт на «Обзор»', (
      tester,
    ) async {
      await pumpShell(tester);
      final router = GoRouter.of(tester.element(find.byType(AppNavBar)));
      router.go('/graphs');
      await tester.pumpAndSettle();
      expect(router.state.matchedLocation, '/home');
    });

    testWidgets(
      'без входа вкладки недоступны: /ai, /deadlines и /more ведут на экран кода',
      (tester) async {
        final f = AuthFixture(stored: null);
        await pumpShell(tester, authFixture: f);
        expect(find.byType(AppNavBar), findsNothing);
        final router = GoRouter.of(
          tester.element(find.text('Введите код активации')),
        );
        for (final path in ['/ai', '/deadlines', '/more']) {
          router.go(path);
          await tester.pumpAndSettle();
          expect(
            find.text('Введите код активации'),
            findsOneWidget,
            reason: path,
          );
          expect(find.byType(AppNavBar), findsNothing);
        }
      },
    );
  });

  group('экраны входа, блокировки и «Нет связи» без навигации', () {
    testWidgets('блокировка', (tester) async {
      final f = AuthFixture()..faceIdReturns([UnlockResult.cancelled]);
      await pumpShell(tester, authFixture: f);
      expect(find.text('Введите код'), findsOneWidget);
      expect(find.byType(AppNavBar), findsNothing);
    });

    testWidgets('«Нет связи»', (tester) async {
      final f = AuthFixture()..meThrows(const ApiNetworkError());
      await pumpShell(tester, authFixture: f);
      expect(find.textContaining('Нет связи с сервером'), findsOneWidget);
      expect(find.byType(AppNavBar), findsNothing);
    });

    testWidgets(
      'после блокировки в фоне оболочка уходит, после разблокировки возвращается',
      (tester) async {
        final f = AuthFixture();
        final h = await pumpShell(tester, authFixture: f);
        await openTab(tester, 'Ещё');
        expect(find.byType(AppNavBar), findsOneWidget);
        h.auth.onAppPaused();
        f.now = f.now.add(const Duration(minutes: 6));
        f.faceIdReturns([UnlockResult.cancelled, UnlockResult.success]);
        await h.auth.onAppResumed();
        await tester.pumpAndSettle();
        expect(find.byType(AppNavBar), findsNothing);
        expect(find.text('Введите код'), findsOneWidget);
        await tester.tap(faceIdKey);
        await tester.pumpAndSettle();
        // после разблокировки снова открыта первая вкладка и данные загружены заново
        expect(find.byType(AppNavBar), findsOneWidget);
        expect(find.text('Главное сегодня'), findsOneWidget);
      },
    );
  });

  group('панель вкладок: вид по макету', () {
    testWidgets(
      'высота 64, белая, линия сверху, у каждой вкладки цель не меньше 44',
      (tester) async {
        await pumpShell(tester);
        final bar = tester.getRect(find.byType(AppNavBar));
        expect(bar.height, navBarHeight);
        expect(bar.bottom, 874);
        final container = tester.widget<Container>(
          find
              .descendant(
                of: find.byType(AppNavBar),
                matching: find.byType(Container),
              )
              .first,
        );
        expect((container.decoration! as BoxDecoration).color, AppColors.card);
        // линия сверху рисуется поверх (места не занимает)
        expect(
          ((container.foregroundDecoration! as BoxDecoration).border! as Border)
              .top
              .color,
          AppColors.cardBorder,
        );
        for (final l in ['Обзор', 'Графики', 'ИИ', 'Сроки', 'Ещё']) {
          final r = tester.getRect(nav(l));
          expect(r.height, greaterThanOrEqualTo(44), reason: l);
          expect(r.width, greaterThanOrEqualTo(44), reason: l);
        }
        // вкладки делят ширину поровну
        expect(tester.getRect(nav('Обзор')).width, closeTo(402 / 5, 0.5));
      },
    );

    testWidgets(
      'выбранная: акцент, жирнее, закрашенный значок; остальные серые обычные',
      (tester) async {
        await pumpShell(tester);
        TextStyle styleOf(String l) => tester
            .widget<Text>(
              find.descendant(of: nav(l), matching: find.byType(Text)),
            )
            .style!;
        expect(styleOf('Обзор').color, AppColors.accent);
        expect(styleOf('Обзор').fontWeight, FontWeight.w600);
        expect(styleOf('Сроки').color, AppColors.textSecondary);
        expect(styleOf('Сроки').fontWeight, FontWeight.w400);
        expect(styleOf('Обзор').fontSize, 12);
        Icon iconOf(String l) => tester.widget<Icon>(
          find.descendant(of: nav(l), matching: find.byType(Icon)),
        );
        expect(iconOf('Обзор').icon, Icons.home_rounded);
        expect(iconOf('Сроки').icon, Icons.calendar_today_outlined);
        expect(iconOf('Обзор').color, AppColors.accent);
        expect(iconOf('Сроки').color, AppColors.textSecondary);
        await openTab(tester, 'Сроки');
        expect(styleOf('Сроки').color, AppColors.accent);
        expect(styleOf('Сроки').fontWeight, FontWeight.w600);
        expect(iconOf('Сроки').icon, Icons.calendar_month_rounded);
        expect(iconOf('Обзор').icon, Icons.home_outlined);
      },
    );

    testWidgets(
      'панель на экране с вырезом внизу: белая заливка под домашним индикатором',
      (tester) async {
        await pumpShell(tester);
        tester.view.padding = const FakeViewPadding(bottom: 34);
        await tester.pumpAndSettle();
        final bar = tester.getRect(find.byType(AppNavBar));
        expect(bar.height, navBarHeight + 34);
        expect(tester.getRect(nav('Обзор')).height, navBarHeight);
        addTearDown(tester.view.resetPadding);
      },
    );
  });

  group('панель: линия и проверка контраста Flutter', () {
    // `textContrastGuideline` берёт прямоугольник самого Text подписи плюс 4 pt вокруг и по пикселям экрана ищет самый
    // частый светлый и самый частый тёмный цвет. Если в этот прямоугольник попадает линия панели (E3E0D6), а у короткого
    // тонкого слова чернил мало, «тёмным» станет линия и контраст выйдет около 1,3. Свойство «линия вне прямоугольника
    // каждой подписи» держим тестом, чтобы такое не вернулось.
    const iphone = FakeViewPadding(top: 62 * 3, bottom: 34 * 3);
    for (final scale in const [1.0, 2.0, maxIosScale]) {
      for (final size in const [Size(402, 874), Size(320, 568)]) {
        testWidgets(
          'масштаб $scale, ${size.width.toInt()}×${size.height.toInt()}: линия панели не задевает область проверки '
          'ни одной подписи',
          (tester) async {
            await pumpShell(
              tester,
              size: size,
              textScale: scale,
              devicePixelRatio: 3,
              insets: iphone,
            );
            final bar = tester.getRect(find.byType(AppNavBar));
            // толщина линии берётся из самой панели, а не из константы: утолщённая линия тоже должна ловиться
            final barBox = tester.widget<Container>(
              find
                  .descendant(
                    of: find.byType(AppNavBar),
                    matching: find.byType(Container),
                  )
                  .first,
            );
            final lineBottom =
                ((barBox.foregroundDecoration! as BoxDecoration).border!
                        as Border)
                    .top
                    .width;
            expect(lineBottom, greaterThan(0));
            for (final l in ['Обзор', 'Графики', 'ИИ', 'Сроки', 'Ещё']) {
              final text = tester.getRect(
                find.descendant(of: nav(l), matching: find.byType(Text)),
              );
              final checked = text.inflate(
                4,
              ); // как в MinimumTextContrastGuideline
              expect(
                checked.top,
                greaterThanOrEqualTo(bar.top + lineBottom),
                reason:
                    '$l: линия панели не должна попадать в область проверки текста',
              );
              // У выделенной «ИИ» под подписью круг 40 (содержимое 58 из 64, при масштабе подписи 1,3 — около 63): прямоугольник
              // проверки с запасом 4 pt заходит ниже вкладки. Ниже вкладки у панели только её же белая заливка под домашним
              // индикатором (или край экрана), там нет ни линии, ни соседней подписи, поэтому для неё предел — низ панели.
              final limit = l == 'ИИ'
                  ? bar.bottom
                  : tester.getRect(nav(l)).bottom;
              expect(
                checked.bottom,
                lessThanOrEqualTo(limit),
                reason: '$l: область проверки не выходит за вкладку',
              );
              // и сама вкладка не обрезана линией: цель касания по-прежнему 64
              expect(tester.getRect(nav(l)).height, navBarHeight, reason: l);
            }
          },
        );
      }
    }

    // Пиксельная `textContrastGuideline` берёт «самый частый тёмный цвет» в прямоугольнике слова, и для тонкого короткого слова
    // на 12 pt это сглаженный пиксель, а не цвет текста: результат зависит от растеризатора шрифта. У владельца (macOS) подпись
    // «Ещё» давала 1,43 на устройстве и 6,2 в тесте; в CI на Linux подписи «Сроки» и «Обзор» дали 2,15 и 2,98 при настоящих
    // 6,17:1 (прогон 46182999206; цвет подписи #596270 на белом считается точно). Поэтому, как в слое 5, подписи вкладок
    // проверяются расчётом по цветам (`checkNavLabelContrast`, одинаков на любой ОС), а пикселями — всё остальное на экране
    // (`textContrastExceptNavTabs`: пропускает только узлы вкладок, их число и цвета расчёт проверяет сам).
    for (final tab in const ['Обзор', 'Сроки']) {
      testWidgets(
        'контраст на «$tab» с панелью: подписи вкладок расчётом, остальное пикселями; dpr 3, вставки iPhone, масштаб 1,0',
        (tester) async {
          final handle = tester.ensureSemantics();
          await pumpShell(tester, devicePixelRatio: 3, insets: iphone);
          if (tab != 'Обзор') await openTab(tester, tab);
          _expectNavLabelContrast(tester);
          await expectLater(tester, meetsGuideline(textContrastExceptNavTabs));
          handle.dispose();
        },
      );
    }
  });

  group('семантика: «выбрано»', () {
    testWidgets('вкладка — кнопка с подписью, выбранная помечена', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpShell(tester);
      expect(isSelected(tester, 'Обзор'), isTrue);
      for (final l in ['Графики', 'ИИ', 'Сроки', 'Ещё']) {
        expect(isSelected(tester, l), isFalse, reason: l);
      }
      for (final l in ['Обзор', 'Графики', 'ИИ', 'Сроки', 'Ещё']) {
        final data = tester.getSemantics(nav(l)).getSemanticsData();
        // VoiceOver читает «ИИ» как «Спросить ИИ» (видимая подпись и ключ прежние)
        expect(data.label, l == 'ИИ' ? 'Спросить ИИ' : l);
        expect(data.flagsCollection.isButton, isTrue);
        expect(data.hasAction(SemanticsAction.tap), isTrue);
      }
      await openTab(tester, 'Ещё');
      expect(isSelected(tester, 'Ещё'), isTrue);
      expect(isSelected(tester, 'Обзор'), isFalse);
      handle.dispose();
    });

    testWidgets('значок и подпись читаются одним узлом, без дублей', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpShell(tester);
      // на «Обзоре» есть и заголовок «Обзор», поэтому ищем только внутри панели
      expect(
        find.descendant(
          of: find.byType(AppNavBar),
          matching: find.bySemanticsLabel('Обзор'),
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    for (final scale in const [1.0, 2.0]) {
      testWidgets('метки, области нажатия, контраст панели, масштаб $scale', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await pumpShell(tester, textScale: scale);
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        _expectNavLabelContrast(tester);
        await expectLater(tester, meetsGuideline(textContrastExceptNavTabs));
        handle.dispose();
      });
    }
  });

  group('подписи вкладок при крупном шрифте', () {
    for (final width in const [360.0, 402.0]) {
      for (final scale in const [1.0, 2.0, maxIosScale]) {
        testWidgets(
          'ширина $width, масштаб $scale: подпись целиком, одна строка, высота панели 64',
          (tester) async {
            await pumpShell(tester, size: Size(width, 800), textScale: scale);
            expect(tester.takeException(), isNull);
            expect(tester.getRect(find.byType(AppNavBar)).height, navBarHeight);
            for (final l in ['Обзор', 'Графики', 'ИИ', 'Сроки', 'Ещё']) {
              final text = find.descendant(
                of: nav(l),
                matching: find.byType(Text),
              );
              final paragraph =
                  find
                          .descendant(of: text, matching: find.byType(RichText))
                          .evaluate()
                          .first
                          .renderObject!
                      as RenderParagraph;
              // одна строка (слово не перенесено и не разорвано)
              expect(
                paragraph.getMinIntrinsicHeight(double.infinity),
                closeTo(paragraph.size.height, 0.5),
                reason: l,
              );
              // подпись внутри своей вкладки по ширине
              final box = MatrixUtils.transformRect(
                paragraph.getTransformTo(null),
                Offset.zero & paragraph.size,
              );
              final item = tester.getRect(nav(l));
              expect(
                box.left,
                greaterThanOrEqualTo(item.left - 0.5),
                reason: l,
              );
              expect(box.right, lessThanOrEqualTo(item.right + 0.5), reason: l);
              // подпись не выше ограничения: масштаб текста не больше 1,3
              expect(
                paragraph.textScaler.scale(100) / 100,
                lessThanOrEqualTo(navLabelMaxTextScale + 1e-9),
                reason: l,
              );
              // подпись ниже значка и целиком внутри панели
              expect(
                box.bottom,
                lessThanOrEqualTo(
                  tester.getRect(find.byType(AppNavBar)).bottom + 0.5,
                ),
                reason: l,
              );
            }
          },
        );
      }
    }

    testWidgets('до масштаба 1,3 подпись растёт как обычный текст', (
      tester,
    ) async {
      await pumpShell(tester, textScale: 1.0);
      double scaleOf() =>
          (find
                      .descendant(
                        of: find.descendant(
                          of: nav('Сроки'),
                          matching: find.byType(Text),
                        ),
                        matching: find.byType(RichText),
                      )
                      .evaluate()
                      .first
                      .renderObject!
                  as RenderParagraph)
              .textScaler
              .scale(100) /
          100;
      expect(scaleOf(), 1.0);
      await pumpShell(tester, textScale: 1.2);
      expect(scaleOf(), closeTo(1.2, 1e-9));
      await pumpShell(tester, textScale: 2.0);
      expect(scaleOf(), closeTo(navLabelMaxTextScale, 1e-9));
    });
  });

  group('пять вкладок: «ИИ» по центру панели', () {
    const five = appDestinations;

    Future<void> pumpBar(
      WidgetTester tester, {
      int current = 0,
      double width = 360,
      double scale = 1.0,
      void Function(int)? onSelect,
    }) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            bottomNavigationBar: AppNavBar(
              destinations: five,
              currentIndex: current,
              onSelect: onSelect ?? (_) {},
            ),
          ),
        ),
      );
    }

    testWidgets(
      'пять вкладок, центральная — акцентный круг 40 с белым значком',
      (tester) async {
        await pumpBar(tester, current: 2);
        final circle = find.descendant(
          of: nav('ИИ'),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration! as BoxDecoration).shape == BoxShape.circle,
          ),
        );
        expect(tester.getSize(circle), const Size(40, 40));
        expect(
          (tester.widget<Container>(circle).decoration! as BoxDecoration).color,
          AppColors.accent,
        );
        expect(
          tester
              .widget<Icon>(
                find.descendant(of: circle, matching: find.byType(Icon)),
              )
              .color,
          Colors.white,
        );
        // центральная вкладка по центру
        expect(tester.getCenter(nav('ИИ')).dx, closeTo(180, 0.5));
        // у остальных круга нет
        expect(
          find.descendant(
            of: nav('Графики'),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration! as BoxDecoration).shape == BoxShape.circle,
            ),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'подпись центральной акцентная и жирная даже когда выбрана другая',
      (tester) async {
        await pumpBar(tester, current: 0);
        final style = tester
            .widget<Text>(
              find.descendant(of: nav('ИИ'), matching: find.byType(Text)),
            )
            .style!;
        expect(style.color, AppColors.accent);
        expect(style.fontWeight, FontWeight.w600);
      },
    );

    testWidgets('тап сообщает индекс вкладки', (tester) async {
      final taps = <int>[];
      await pumpBar(tester, onSelect: taps.add);
      await tester.tap(nav('Графики'));
      await tester.tap(nav('ИИ'));
      await tester.tap(nav('Ещё'));
      expect(taps, [1, 2, 4]);
    });

    for (final scale in const [1.0, 2.0, maxIosScale]) {
      testWidgets(
        'на 360 pt при масштабе $scale ни одна подпись не рвётся и не вылезает',
        (tester) async {
          await pumpBar(tester, scale: scale);
          expect(tester.takeException(), isNull);
          for (final d in five) {
            final text = find.descendant(
              of: nav(d.label),
              matching: find.byType(Text),
            );
            final paragraph =
                find
                        .descendant(of: text, matching: find.byType(RichText))
                        .evaluate()
                        .first
                        .renderObject!
                    as RenderParagraph;
            expect(
              paragraph.getMinIntrinsicHeight(double.infinity),
              closeTo(paragraph.size.height, 0.5),
              reason: d.label,
            );
            final box = MatrixUtils.transformRect(
              paragraph.getTransformTo(null),
              Offset.zero & paragraph.size,
            );
            final item = tester.getRect(nav(d.label));
            expect(
              box.left,
              greaterThanOrEqualTo(item.left - 0.5),
              reason: d.label,
            );
            expect(
              box.right,
              lessThanOrEqualTo(item.right + 0.5),
              reason: d.label,
            );
            expect(item.height, greaterThanOrEqualTo(44));
          }
        },
      );
    }
  });
}
