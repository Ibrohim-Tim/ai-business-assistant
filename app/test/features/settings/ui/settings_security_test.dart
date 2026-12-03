import 'dart:ui' show Tristate;

import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/auth/domain/auto_lock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';

import '../../../app/shell_test.dart' show openTab;
import '../../../support/auth_fixture.dart';
import '../../../support/pin_ui.dart';
import '../../../support/roboto.dart';
import 'settings_screen_test.dart' show openSettings;

// Раздел «Безопасность» настроек (этап S2): строки, автоблокировка, переключатель Face ID, смена кода. Коды выдуманные.

AuthFixture fixture({bool faceId = true, bool biometrics = true}) {
  final f = AuthFixture(faceId: faceId);
  when(() => f.biometrics.canUseFaceId()).thenAnswer((_) async => biometrics);
  return f;
}

Finder rowText(String key, String text) =>
    find.descendant(of: find.byKey(Key(key)), matching: find.text(text));

Future<void> enterPin(WidgetTester tester, String pin) async {
  await tapPin(tester, pin);
  await tester.pumpAndSettle();
}

bool toggledOn(WidgetTester tester, String key) =>
    tester
        .getSemantics(find.byKey(Key(key)))
        .getSemanticsData()
        .flagsCollection
        .isToggled ==
    Tristate.isTrue;

void main() {
  setUpAll(loadRoboto);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('строки раздела', () {
    testWidgets(
      'значения по умолчанию: код «Сменить», Face ID включён, автоблокировка 5 минут',
      (tester) async {
        await openSettings(tester, auth: fixture());
        expect(rowText('setting-change-pin', 'Сменить'), findsOneWidget);
        expect(rowText('setting-auto-lock', 'Через 5 минут'), findsOneWidget);
        expect(find.byKey(const Key('setting-face-id')), findsOneWidget);
        expect(toggledOn(tester, 'setting-face-id'), isTrue);
      },
    );

    testWidgets(
      'читаются как одна строка: «подпись, значение», у Face ID переключатель',
      (tester) async {
        final handle = tester.ensureSemantics();
        await openSettings(tester, auth: fixture());
        expect(
          tester.getSemantics(find.byKey(const Key('setting-auto-lock'))).label,
          'Автоблокировка, Через 5 минут',
        );
        expect(
          tester
              .getSemantics(find.byKey(const Key('setting-change-pin')))
              .label,
          'Код доступа, Сменить',
        );
        final faceId = tester.getSemantics(
          find.byKey(const Key('setting-face-id')),
        );
        expect(faceId.label, 'Face ID');
        handle.dispose();
      },
    );

    testWidgets('цели нажатия не меньше 44 pt', (tester) async {
      await openSettings(tester, auth: fixture());
      for (final key in [
        'setting-change-pin',
        'setting-face-id',
        'setting-auto-lock',
      ]) {
        final size = tester.getSize(find.byKey(Key(key)));
        expect(size.height, greaterThanOrEqualTo(44), reason: key);
      }
    });
  });

  group('автоблокировка', () {
    testWidgets(
      'лист предлагает четыре значения, текущее отмечено; выбор записывается в Keychain',
      (tester) async {
        final f = fixture();
        await openSettings(tester, auth: f);
        await tester.tap(find.byKey(const Key('setting-auto-lock')));
        await tester.pumpAndSettle();
        for (final v in AutoLock.values) {
          expect(find.byKey(Key('auto-lock-${v.name}')), findsOneWidget);
        }
        expect(
          find.text('Через сколько после ухода из приложения снова нужен код.'),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('auto-lock-fiveMinutes')),
            matching: find.byIcon(Icons.check_rounded),
          ),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('auto-lock-immediately')));
        await tester.pumpAndSettle();
        expect(rowText('setting-auto-lock', 'Сразу'), findsOneWidget);
        expect(f.pins.autoLock, AutoLock.immediately);
      },
    );

    testWidgets('не записалось: прежнее значение и сообщение', (tester) async {
      final f = fixture();
      f.pins.failWriteAutoLock = true;
      await openSettings(tester, auth: f);
      await tester.tap(find.byKey(const Key('setting-auto-lock')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('auto-lock-oneMinute')));
      await tester.pumpAndSettle();
      expect(rowText('setting-auto-lock', 'Через 5 минут'), findsOneWidget);
      expect(
        find.text(
          'Не удалось записать настройку на телефоне. Прежнее значение осталось.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('значение из Keychain показывается при открытии', (
      tester,
    ) async {
      final f = fixture();
      f.pins.autoLock = AutoLock.fifteenMinutes;
      await openSettings(tester, auth: f);
      expect(rowText('setting-auto-lock', 'Через 15 минут'), findsOneWidget);
    });
  });

  group('Face ID', () {
    testWidgets('выключение без проверки, признак пишется', (tester) async {
      final f = fixture();
      await openSettings(tester, auth: f);
      await tester.tap(find.byKey(const Key('setting-face-id')));
      await tester.pumpAndSettle();
      expect(toggledOn(tester, 'setting-face-id'), isFalse);
      expect(f.pins.faceId, isFalse);
    });

    testWidgets('включение: проверка Face ID сейчас, потом признак', (
      tester,
    ) async {
      final f = fixture();
      await openSettings(tester, auth: f);
      await tester.tap(find.byKey(const Key('setting-face-id')));
      await tester.pumpAndSettle();
      f.faceIdReturns([UnlockResult.success]);
      await tester.tap(find.byKey(const Key('setting-face-id')));
      await tester.pumpAndSettle();
      expect(toggledOn(tester, 'setting-face-id'), isTrue);
      expect(f.pins.faceId, isTrue);
      verify(
        () => f.biometrics.authenticate(reason: 'Включить вход по Face ID'),
      ).called(1);
    });

    testWidgets('проверка не прошла: остаётся выключенным и сообщение', (
      tester,
    ) async {
      final f = fixture();
      await openSettings(tester, auth: f);
      await tester.tap(find.byKey(const Key('setting-face-id')));
      await tester.pumpAndSettle();
      f.faceIdReturns([UnlockResult.cancelled]);
      await tester.tap(find.byKey(const Key('setting-face-id')));
      await tester.pumpAndSettle();
      expect(toggledOn(tester, 'setting-face-id'), isFalse);
      expect(f.pins.faceId, isFalse);
      expect(
        find.text(
          'Face ID не включён: проверка не прошла. Попробуйте ещё раз.',
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'на телефоне нет Face ID и он выключен: строка неактивна с пояснением',
      (tester) async {
        final f = fixture(biometrics: false);
        await openSettings(tester, auth: f);
        clearInteractions(f.biometrics);
        await tester.tap(find.byKey(const Key('setting-face-id')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Face ID не настроен на этом телефоне'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('setting-face-id')));
        await tester.pumpAndSettle();
        expect(toggledOn(tester, 'setting-face-id'), isFalse);
        verifyNever(
          () => f.biometrics.authenticate(reason: any(named: 'reason')),
        );
      },
    );
  });

  group('смена кода', () {
    Future<AuthFixture> openChange(
      WidgetTester tester, {
      AuthFixture? f,
    }) async {
      final fx = f ?? fixture();
      await openSettings(tester, auth: fx);
      await tester.tap(find.byKey(const Key('setting-change-pin')));
      await tester.pumpAndSettle();
      return fx;
    }

    testWidgets(
      'весь путь: текущий, простой новый отвергнут, несовпавший повтор, успех; код записан, Face ID остался',
      (tester) async {
        final f = await openChange(tester);
        expect(find.text('Введите текущий код'), findsOneWidget);
        await enterPin(tester, wrongPin);
        expect(find.text('Неверный код. Осталось 4 попытки'), findsOneWidget);
        expect(find.text('Введите текущий код'), findsOneWidget);
        await enterPin(tester, testPin);
        expect(find.text('Новый код'), findsOneWidget);
        await enterPin(tester, '12345');
        expect(find.text('Слишком простой код'), findsOneWidget);
        expect(find.text('Новый код'), findsOneWidget);
        await enterPin(tester, otherPin);
        expect(find.text('Повторите новый код'), findsOneWidget);
        await enterPin(tester, wrongPin);
        expect(find.text('Коды не совпали'), findsOneWidget);
        expect(find.text('Новый код'), findsOneWidget);
        await enterPin(tester, otherPin);
        await enterPin(tester, otherPin);
        expect(find.byKey(const Key('settings-title')), findsOneWidget);
        expect(find.text('Код изменён'), findsOneWidget);
        expect(f.pins.record, f.hasher.recordFor(otherPin));
        expect(f.pins.faceId, isTrue);
        expect(f.pins.failures, 0);
      },
    );

    testWidgets('«Отмена» возвращает на настройки, код не меняется', (
      tester,
    ) async {
      final f = await openChange(tester);
      await tester.tap(find.byKey(const Key('change-pin-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings-title')), findsOneWidget);
      expect(find.text('Код изменён'), findsNothing);
      expect(f.pins.record, f.hasher.recordFor(testPin));
    });

    testWidgets(
      'после отмены на втором шаге подтверждение текущего кода не остаётся в силе',
      (tester) async {
        final f = await openChange(tester);
        await enterPin(tester, testPin);
        expect(find.text('Новый код'), findsOneWidget);
        await tester.tap(find.byKey(const Key('change-pin-cancel')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('setting-change-pin')));
        await tester.pumpAndSettle();
        expect(
          find.text('Введите текущий код'),
          findsOneWidget,
          reason: 'снова с текущего кода',
        );
        expect(f.pins.record, f.hasher.recordFor(testPin));
      },
    );

    testWidgets('пять неверных подряд: пауза с отсчётом, ввод закрыт', (
      tester,
    ) async {
      final f = await openChange(tester);
      for (var i = 0; i < 5; i++) {
        await enterPin(tester, wrongPin);
      }
      expect(
        find.text('Слишком много неверных вводов. Повторите через 30 с.'),
        findsOneWidget,
      );
      expect(f.pins.failures, 5);
      await tapPin(tester, testPin);
      await tester.pump();
      expect(
        f.pins.failures,
        5,
        reason: 'во время паузы ввод не засчитывается',
      );
      f.now = f.now.add(const Duration(seconds: 31));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Слишком много неверных вводов'),
        findsNothing,
      );
    });

    testWidgets('десять неверных: данные входа стёрты, экран кода активации', (
      tester,
    ) async {
      final f = await openChange(tester);
      for (var i = 0; i < 10; i++) {
        if (i == 5) {
          f.now = f.now.add(const Duration(seconds: 31));
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();
        }
        await enterPin(tester, wrongPin);
      }
      expect(f.pins.isEmpty, isTrue);
      expect(find.byKey(const Key('settings-title')), findsNothing);
      expect(find.text('Введите текущий код'), findsNothing);
    });

    for (final scale in [2.0, 3.1176]) {
      testWidgets(
        'пять цифр и клавиатура помещаются на узком экране, масштаб $scale',
        (tester) async {
          await openSettings(
            tester,
            auth: fixture(),
            size: const Size(320, 568),
            textScale: scale,
          );
          await tester.scrollUntilVisible(
            find.byKey(const Key('setting-change-pin')),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(
            find.byKey(const Key('setting-change-pin')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('setting-change-pin')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Введите текущий код'), findsOneWidget);
          expect(digitKey('5'), findsOneWidget);
          await enterPin(tester, testPin);
          expect(tester.takeException(), isNull);
          expect(find.text('Новый код'), findsOneWidget);
        },
      );
    }
  });

  group('Скрывать суммы', () {
    final money = RegExp(r'\d[\d\s\u00A0,]*\u20BD');

    testWidgets(
      'строка есть, по умолчанию выключена, читается как переключатель',
      (tester) async {
        final handle = tester.ensureSemantics();
        await openSettings(tester, auth: fixture());
        expect(find.byKey(const Key('setting-hide-amounts')), findsOneWidget);
        expect(toggledOn(tester, 'setting-hide-amounts'), isFalse);
        final node = tester.getSemantics(
          find.byKey(const Key('setting-hide-amounts')),
        );
        expect(node.label, contains('Скрывать суммы'));
        handle.dispose();
      },
    );

    testWidgets(
      'включение: значение сохраняется, суммы на «Обзоре» заменены; выключение возвращает',
      (tester) async {
        final store = MemorySettingsStore();
        final cubit = SettingsCubit(store);
        addTearDown(cubit.close);
        await openSettings(tester, auth: fixture(), settings: cubit);
        await tester.tap(find.byKey(const Key('setting-hide-amounts')));
        await tester.pumpAndSettle();
        expect(toggledOn(tester, 'setting-hide-amounts'), isTrue);
        expect((await store.read()).hideAmounts, isTrue);
        await tester.tap(find.byKey(const Key('settings-back')));
        await tester.pumpAndSettle();
        await openTab(tester, 'Обзор');
        expect(find.textContaining(money), findsNothing);
        expect(find.textContaining('•••'), findsWidgets);
        await openTab(tester, 'Ещё');
        await tester.tap(find.byKey(const Key('open-settings')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('setting-hide-amounts')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings-back')));
        await tester.pumpAndSettle();
        await openTab(tester, 'Обзор');
        expect(find.textContaining(money), findsWidgets);
      },
    );
  });

  group('поиск', () {
    testWidgets(
      '«пин», «биометрия», «блокировка» находят свои строки, остальное скрыто',
      (tester) async {
        await openSettings(tester, auth: fixture());
        for (final (query, key) in [
          ('пин', 'setting-change-pin'),
          ('биометрия', 'setting-face-id'),
          ('блокировка', 'setting-auto-lock'),
        ]) {
          await tester.enterText(
            find.byKey(const Key('settings-search')),
            query,
          );
          await tester.pumpAndSettle();
          expect(find.byKey(Key(key)), findsOneWidget, reason: query);
          expect(
            find.byKey(const Key('setting-theme')),
            findsNothing,
            reason: query,
          );
          expect(find.text('Безопасность'), findsOneWidget, reason: query);
          expect(find.text('Внешний вид'), findsNothing, reason: query);
        }
      },
    );
  });
}
