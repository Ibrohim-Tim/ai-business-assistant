import 'dart:ui' show Tristate;

import 'package:app/app/shell.dart';
import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:app/features/settings/ui/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;

import 'package:app/core/notifications/reminder_scheduler.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/settings_fixture.dart';

import 'package:app/features/subscription/data/subscription_models.dart';

import '../../../support/layout_checks.dart';
import '../../../support/roboto.dart';

const double maxIosScale = 3.1176;

Future<SettingsCubit> openSettings(
  WidgetTester tester, {
  Size size = const Size(402, 874),
  double textScale = 1.0,
  SettingsCubit? settings,
  AuthFixture? auth,
  SettingsFixture? settingsApi,
  ReminderScheduler? reminders,
}) async {
  final cubit = settings ?? SettingsCubit(MemorySettingsStore());
  addTearDown(cubit.close);
  await pumpShell(
    tester,
    size: size,
    textScale: textScale,
    settings: cubit,
    authFixture: auth,
    settingsFixture: settingsApi,
    reminders: reminders,
  );
  await openTab(tester, 'Ещё');
  // на узком экране при крупном шрифте строка настроек ниже видимой части «Ещё»
  await tester.scrollUntilVisible(
    find.byKey(const Key('open-settings')),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.ensureVisible(find.byKey(const Key('open-settings')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('open-settings')));
  await tester.pumpAndSettle();
  return cubit;
}

/// Прокручивает ленивый список настроек до строки [key]: строки ниже экрана не построены, пока их не показали.
Future<void> revealSetting(WidgetTester t, String key) async {
  await t.scrollUntilVisible(
    find.byKey(Key(key)),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await t.ensureVisible(find.byKey(Key(key)));
  await t.pumpAndSettle();
}

MaterialApp appWidget(WidgetTester t) =>
    t.widget<MaterialApp>(find.byType(MaterialApp));

double textScaleOf(WidgetTester t) =>
    MediaQuery.textScalerOf(t.element(find.byKey(const Key('setting-theme'))))
        .scale(100) /
    100;

Future<void> search(WidgetTester t, String q) async {
  await t.enterText(find.byKey(const Key('settings-search')), q);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadRoboto);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('вход из «Ещё»', () {
    testWidgets(
      'строка «Настройки» открывает экран без панели вкладок, «назад» возвращает на «Ещё»',
      (tester) async {
        await openSettings(tester);
        expect(find.byKey(const Key('settings-title')), findsOneWidget);
        expect(find.byType(AppNavBar), findsNothing);
        await tester.tap(find.byKey(const Key('settings-back')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('settings-title')), findsNothing);
        expect(find.byKey(const Key('open-settings')), findsOneWidget);
        expect(find.byType(AppNavBar), findsOneWidget);
      },
    );
  });

  group('низ экрана', () {
    testWidgets(
      'список идёт до нижнего края, последняя строка прокручивается выше индикатора «домой»',
      (t) async {
        const inset = FakeViewPadding(top: 47, bottom: 34);
        // вставки задаёт `pumpShell` до первого кадра
        final cubit = SettingsCubit(MemorySettingsStore());
        addTearDown(cubit.close);
        await pumpShell(t, settings: cubit, insets: inset);
        await openTab(t, 'Ещё');
        await t.scrollUntilVisible(
          find.byKey(const Key('open-settings')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await t.ensureVisible(find.byKey(const Key('open-settings')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('open-settings')));
        await t.pumpAndSettle();

        final list = find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        );
        final position = t.state<ScrollableState>(list.first).position;
        expect(t.getRect(find.byType(ListView).first).bottom, 874);
        for (var i = 0; i < 12; i++) {
          position.jumpTo(position.maxScrollExtent);
          await t.pump();
        }
        // в конце списка последний построенный текст лежит не ниже индикатора «домой»
        final lastText = find
            .descendant(of: find.byType(ListView), matching: find.byType(Text))
            .last;
        expect(t.getRect(lastText).bottom, lessThanOrEqualTo(874 - 34 + 0.5));
      },
    );
  });

  group('содержимое', () {
    testWidgets(
      'разделы «Внешний вид», «Безопасность» и «Аккаунт», только работающие строки',
      (tester) async {
        // высокий экран: строки ниже видимой части ленивого списка не строятся
        await openSettings(tester, size: const Size(402, 3000));
        expect(find.text('Внешний вид'), findsOneWidget);
        expect(find.text('Безопасность'), findsOneWidget);
        expect(find.text('Аккаунт'), findsOneWidget);
        expect(find.text('Данные'), findsOneWidget);
        expect(find.text('Облачная обработка'), findsOneWidget);
        expect(find.text('Поддержка'), findsOneWidget);
        expect(find.text('Код доступа'), findsOneWidget);
        expect(find.text('Face ID'), findsOneWidget);
        expect(find.text('Автоблокировка'), findsOneWidget);
        expect(find.text('Скрывать суммы'), findsOneWidget);
        expect(find.text('Тема'), findsOneWidget);
        expect(find.text('Размер текста'), findsOneWidget);
        expect(find.text('О приложении'), findsOneWidget);
        // настройки следующих этапов не показываются
        for (final hidden in ['Политика']) {
          expect(find.text(hidden), findsNothing, reason: hidden);
        }
        expect(find.text('Как в системе'), findsNWidgets(2));
      },
    );
  });

  group('поиск', () {
    testWidgets('«тёмная» оставляет «Тема» и прячет раздел «Аккаунт»', (
      tester,
    ) async {
      await openSettings(tester);
      await search(tester, 'тёмная');
      expect(find.byKey(const Key('setting-theme')), findsOneWidget);
      expect(find.byKey(const Key('setting-text-size')), findsNothing);
      expect(find.byKey(const Key('setting-about')), findsNothing);
      expect(find.text('Аккаунт'), findsNothing);
      expect(find.text('Внешний вид'), findsOneWidget);
    });

    testWidgets('«версия» оставляет «О приложении» и прячет «Внешний вид»', (
      tester,
    ) async {
      await openSettings(tester);
      await search(tester, 'версия');
      expect(find.byKey(const Key('setting-about')), findsOneWidget);
      expect(find.text('Внешний вид'), findsNothing);
      expect(find.text('Аккаунт'), findsOneWidget);
    });

    testWidgets('ничего не найдено: сообщение и подсказка, разделов нет', (
      tester,
    ) async {
      await openSettings(tester);
      await search(tester, 'яяя');
      expect(find.text(settingsNothingFound), findsOneWidget);
      expect(find.text(settingsNothingFoundHint), findsOneWidget);
      expect(find.byKey(const Key('setting-theme')), findsNothing);
      expect(find.text('Внешний вид'), findsNothing);
      expect(find.text('Аккаунт'), findsNothing);
    });

    testWidgets('очистка возвращает всё; кнопка очистки только при тексте', (
      tester,
    ) async {
      await openSettings(tester, size: const Size(402, 3000));
      expect(find.byKey(const Key('settings-search-clear')), findsNothing);
      await search(tester, 'яяя');
      await tester.tap(find.byKey(const Key('settings-search-clear')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings-search-clear')), findsNothing);
      expect(find.byKey(const Key('setting-theme')), findsOneWidget);
      expect(find.byKey(const Key('setting-about')), findsOneWidget);
      expect(find.text(settingsNothingFound), findsNothing);
    });

    testWidgets('запрос не сохраняется: после выхода с экрана поле пусто', (
      tester,
    ) async {
      await openSettings(tester, size: const Size(402, 3000));
      await search(tester, 'тема');
      await tester.tap(find.byKey(const Key('settings-back')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open-settings')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('settings-search')))
            .controller!
            .text,
        isEmpty,
      );
      expect(find.byKey(const Key('setting-about')), findsOneWidget);
    });
  });

  group('тема', () {
    testWidgets('выбор «Тёмная» применяется сразу и записывается', (
      tester,
    ) async {
      final cubit = await openSettings(tester);
      expect(appWidget(tester).themeMode, ThemeMode.system);
      await tester.tap(find.byKey(const Key('setting-theme')));
      await tester.pumpAndSettle();
      // на текущем значении галочка
      expect(
        find.descendant(
          of: find.byKey(const Key('theme-system')),
          matching: find.byIcon(Icons.check_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('theme-dark')),
          matching: find.byIcon(Icons.check_rounded),
        ),
        findsNothing,
      );
      await tester.tap(find.byKey(const Key('theme-dark')));
      await tester.pumpAndSettle();
      expect(cubit.state.theme, ThemeChoice.dark);
      expect(appWidget(tester).themeMode, ThemeMode.dark);
      expect(
        Theme.of(tester.element(find.byKey(const Key('settings-title'))))
            .brightness,
        Brightness.dark,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('setting-theme')),
          matching: find.text('Тёмная'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('светлая тема при системной тёмной', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await openSettings(tester);
      expect(
        Theme.of(tester.element(find.byKey(const Key('settings-title'))))
            .brightness,
        Brightness.dark,
      );
      await tester.tap(find.byKey(const Key('setting-theme')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('theme-light')));
      await tester.pumpAndSettle();
      expect(
        Theme.of(tester.element(find.byKey(const Key('settings-title'))))
            .brightness,
        Brightness.light,
      );
    });

    testWidgets('закрытие листа без выбора ничего не меняет', (tester) async {
      final store = MemorySettingsStore();
      final cubit = await openSettings(tester, settings: SettingsCubit(store));
      await tester.tap(find.byKey(const Key('setting-theme')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('theme-dark')), findsNothing);
      expect(cubit.state, AppSettings.defaults);
      expect(store.writes, 0);
    });

    testWidgets(
      'выбор записывается в хранилище устройства под закрытыми кодами',
      (tester) async {
        await openSettings(
          tester,
          settings: SettingsCubit(PreferencesSettingsStore()),
        );
        await tester.tap(find.byKey(const Key('setting-theme')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('theme-dark')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('setting-text-size')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('text-size-larger')));
        await tester.pumpAndSettle();
        expect(
          await PreferencesSettingsStore().read(),
          const AppSettings(
            theme: ThemeChoice.dark,
            textSize: TextSizeChoice.larger,
          ),
        );
      },
    );

    testWidgets(
      'сохранённые тема и размер действуют с первого кадра нового запуска',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          PreferencesSettingsStore.themeKey: 'dark',
          PreferencesSettingsStore.textSizeKey: 'largest',
        });
        final restored = await SettingsCubit.restore(
          PreferencesSettingsStore(),
        );
        addTearDown(restored.close);
        await pumpShell(tester, settings: restored);
        expect(appWidget(tester).themeMode, ThemeMode.dark);
        await openTab(tester, 'Ещё');
        final ctx = tester.element(find.byKey(const Key('open-settings')));
        expect(Theme.of(ctx).brightness, Brightness.dark);
        expect(
          MediaQuery.textScalerOf(ctx).scale(100) / 100,
          closeTo(1.3, 1e-9),
        );
      },
    );

    testWidgets('повреждённое значение в хранилище: тема как в системе', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        PreferencesSettingsStore.themeKey: 'sepia',
      });
      final restored = await SettingsCubit.restore(PreferencesSettingsStore());
      addTearDown(restored.close);
      await pumpShell(tester, settings: restored);
      expect(appWidget(tester).themeMode, ThemeMode.system);
    });
  });

  group('размер текста', () {
    testWidgets('«Крупнее» и «Максимальный» умножают системный масштаб', (
      tester,
    ) async {
      final cubit = await openSettings(tester, textScale: 1.5);
      expect(textScaleOf(tester), closeTo(1.5, 1e-9));
      await tester.tap(find.byKey(const Key('setting-text-size')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('text-size-larger')));
      await tester.pumpAndSettle();
      expect(cubit.state.textSize, TextSizeChoice.larger);
      expect(textScaleOf(tester), closeTo(1.5 * 1.15, 1e-6));
      await tester.tap(find.byKey(const Key('setting-text-size')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('text-size-largest')));
      await tester.pumpAndSettle();
      expect(textScaleOf(tester), closeTo(1.5 * 1.3, 1e-6));
      await tester.tap(find.byKey(const Key('setting-text-size')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('text-size-system')));
      await tester.pumpAndSettle();
      expect(textScaleOf(tester), closeTo(1.5, 1e-9));
    });

    testWidgets('на системном максимуме предел 3,1176 не превышается', (
      tester,
    ) async {
      await openSettings(
        tester,
        textScale: maxIosScale,
        settings: SettingsCubit(
          MemorySettingsStore(
            const AppSettings(textSize: TextSizeChoice.largest),
          ),
          const AppSettings(textSize: TextSizeChoice.largest),
        ),
      );
      expect(textScaleOf(tester), closeTo(maxIosScale, 1e-6));
    });
  });

  group('О приложении', () {
    testWidgets('версия из кода и контакт поддержки из профиля', (
      tester,
    ) async {
      final f = AuthFixture()
        ..meReturns(profileWith(SubscriptionStatus.active));
      await openSettings(tester, auth: f);
      await revealSetting(tester, 'setting-about');
      await tester.tap(find.byKey(const Key('setting-about')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('about-sheet')), findsOneWidget);
      expect(find.text('1.0.0 (1)'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('about-sheet')),
          matching: find.text('@support_example'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('без контакта поддержки строки «Поддержка» нет', (
      tester,
    ) async {
      final f = AuthFixture()..meReturns(testProfile);
      await openSettings(tester, auth: f);
      await revealSetting(tester, 'setting-about');
      await tester.tap(find.byKey(const Key('setting-about')));
      await tester.pumpAndSettle();
      expect(find.text('1.0.0 (1)'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('about-sheet')),
          matching: find.text(aboutSupportLabel),
        ),
        findsNothing,
      );
    });
  });

  group('семантика и цели нажатия', () {
    testWidgets(
      'заголовки, строка читается «подпись, значение», выбранное значение отмечено',
      (tester) async {
        final handle = tester.ensureSemantics();
        await openSettings(tester);
        expect(
          tester.getSemantics(find.byKey(const Key('settings-title'))),
          matchesSemantics(
            label: settingsTitle,
            isHeader: true,
            textDirection: TextDirection.ltr,
          ),
        );
        expect(find.bySemanticsLabel('Тема, Как в системе'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Размер текста, Как в системе'),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel(settingsBackSemantics), findsOneWidget);
        await tester.tap(find.byKey(const Key('setting-theme')));
        await tester.pumpAndSettle();
        final selected = tester.getSemantics(
          find.byKey(const Key('theme-system')),
        );
        expect(
          selected.getSemanticsData().flagsCollection.isSelected,
          Tristate.isTrue,
        );
        final other = tester.getSemantics(find.byKey(const Key('theme-dark')));
        expect(
          other.getSemanticsData().flagsCollection.isSelected,
          isNot(Tristate.isTrue),
        );
        handle.dispose();
      },
    );

    for (final scale in const [1.0, 2.0, maxIosScale]) {
      testWidgets(
        'цели не меньше 44 pt, метки есть, контраст, масштаб $scale',
        (tester) async {
          final handle = tester.ensureSemantics();
          await openSettings(
            tester,
            size: const Size(402, 2400),
            textScale: scale,
          );
          await search(tester, 'т');
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          for (final k in [
            'settings-back',
            'setting-theme',
            'setting-text-size',
            'settings-search-clear',
          ]) {
            final f = find.byKey(Key(k));
            if (f.evaluate().isEmpty) continue;
            expect(
              tester.getSize(f).height,
              greaterThanOrEqualTo(44),
              reason: k,
            );
          }
          handle.dispose();
        },
      );
    }

    testWidgets(
      'лист выбора: строки не ниже 52 и подписи не обрезаны на максимальном шрифте',
      (tester) async {
        await openSettings(
          tester,
          size: const Size(360, 640),
          textScale: maxIosScale,
        );
        await tester.scrollUntilVisible(
          find.byKey(const Key('setting-text-size')),
          80,
          scrollable: find.byType(Scrollable).first,
        );
        await revealSetting(tester, 'setting-text-size');
        await tester.tap(find.byKey(const Key('setting-text-size')));
        await tester.pumpAndSettle();
        for (final v in TextSizeChoice.values) {
          final f = find.byKey(Key('text-size-${v.name}'));
          expect(f, findsOneWidget);
          expect(tester.getSize(f).height, greaterThanOrEqualTo(52));
        }
        expectNothingClipped(tester, 360, skipLimits: {settingsSearchHint});
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('раскладка на узком экране и крупном шрифте', () {
    for (final (w, h) in const [(360.0, 640.0), (402.0, 874.0)]) {
      for (final scale in const [1.0, 2.0, maxIosScale]) {
        testWidgets(
          '${w.toInt()}×${h.toInt()}, масштаб $scale: ничего не обрезано, без переполнения',
          (tester) async {
            await openSettings(tester, size: Size(w, h), textScale: scale);
            expectNothingClipped(tester, w, skipLimits: {settingsSearchHint});
            await search(tester, 'версия');
            expectNothingClipped(tester, w, skipLimits: {settingsSearchHint});
            await search(tester, 'яяя');
            expectNothingClipped(tester, w, skipLimits: {settingsSearchHint});
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });
}
