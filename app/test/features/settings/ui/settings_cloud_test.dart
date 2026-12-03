import 'package:app/core/network/api_error.dart';
import 'package:app/features/settings/bloc/consent_cubit.dart';
import 'package:app/features/settings/data/settings_api.dart';
import 'package:app/features/subscription/data/subscription_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/roboto.dart';
import '../../../support/settings_fixture.dart';
import 'settings_screen_test.dart' show openSettings;

// «Свободные вопросы (облако)» и «Поддержка» (этап S5): согласие живёт на сервере, даётся после показа текста, отзывается сразу.

Future<void> tapRow(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    registerFallbackValue(false);
    loadRoboto();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('согласие на облако', () {
    testWidgets('без api в сборке строка неактивна', (tester) async {
      await openSettings(tester);
      expect(find.text('Недоступно в этой сборке.'), findsOneWidget);
    });

    testWidgets(
      'по умолчанию выключено, поясняет, что вопросы понимаются по ключевым словам',
      (tester) async {
        final api = SettingsFixture();
        await openSettings(tester, settingsApi: api);
        expect(
          find.text('Выключено: вопросы понимаются по ключевым словам.'),
          findsOneWidget,
        );
        verify(api.api.loadCloudConsent).called(1);
      },
    );

    testWidgets(
      'включение: сначала текст согласия с пометкой, согласие уходит после «Согласен»',
      (tester) async {
        final api = SettingsFixture();
        await openSettings(tester, settingsApi: api);
        await tapRow(tester, 'setting-cloud');
        expect(find.byKey(const Key('cloud-sheet')), findsOneWidget);
        expect(
          find.textContaining(
            'Имена контрагентов и сотрудников заменяются номерами',
          ),
          findsOneWidget,
        );
        expect(
          find.text('Текст на проверке до договора с Яндексом.'),
          findsOneWidget,
        );
        expect(
          api.sets,
          isEmpty,
          reason: 'пока не нажато «Согласен», ничего не отправлено',
        );
        await tester.tap(find.byKey(const Key('cloud-agree')));
        await tester.pumpAndSettle();
        expect(api.sets, [true]);
        expect(api.consent.given, isTrue);
        expect(
          find.text('Выключено: вопросы понимаются по ключевым словам.'),
          findsNothing,
        );
      },
    );

    testWidgets('«Отмена» и закрытие листа согласия не дают', (tester) async {
      final api = SettingsFixture();
      await openSettings(tester, settingsApi: api);
      await tapRow(tester, 'setting-cloud');
      await tester.tap(find.byKey(const Key('cloud-cancel')));
      await tester.pumpAndSettle();
      expect(api.sets, isEmpty);
      await tapRow(tester, 'setting-cloud');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(api.sets, isEmpty);
    });

    testWidgets('отзыв одним нажатием, без листа', (tester) async {
      final api = SettingsFixture(initial: consentOn);
      await openSettings(tester, settingsApi: api);
      await tapRow(tester, 'setting-cloud');
      expect(find.byKey(const Key('cloud-sheet')), findsNothing);
      expect(api.sets, [false]);
      expect(
        find.text('Выключено: вопросы понимаются по ключевым словам.'),
        findsOneWidget,
      );
    });

    testWidgets('не загрузилось: «повторить» перечитывает', (tester) async {
      final api = SettingsFixture()..loadThrows(const ApiNetworkError());
      await openSettings(tester, settingsApi: api);
      expect(find.text('Не загрузилось, повторить'), findsOneWidget);
      when(api.api.loadCloudConsent).thenAnswer((_) async => consentOn);
      await tapRow(tester, 'setting-cloud');
      expect(find.text('Не загрузилось, повторить'), findsNothing);
      verify(api.api.loadCloudConsent).called(2);
    });

    testWidgets('нет связи при записи: сообщение, прежнее значение', (
      tester,
    ) async {
      final api = SettingsFixture();
      await openSettings(tester, settingsApi: api);
      api.setThrows(const ApiNetworkError());
      await tapRow(tester, 'setting-cloud');
      await tester.tap(find.byKey(const Key('cloud-agree')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Не удалось сохранить согласие. Проверьте связь и повторите.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Выключено: вопросы понимаются по ключевым словам.'),
        findsOneWidget,
      );
    });

    testWidgets('сервер ждёт другой текст (409): просьба обновить приложение', (
      tester,
    ) async {
      final api = SettingsFixture();
      await openSettings(tester, settingsApi: api);
      api.setThrows(const ConsentVersionMismatch());
      await tapRow(tester, 'setting-cloud');
      await tester.tap(find.byKey(const Key('cloud-agree')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Текст согласия изменился. Обновите приложение, чтобы его прочитать.',
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'на сервере другая версия текста: согласие не отправляется вовсе',
      (tester) async {
        final api = SettingsFixture(
          initial: const CloudConsent(
            given: false,
            requiredVersion: 'новая-версия',
          ),
        );
        await openSettings(tester, settingsApi: api);
        await tapRow(tester, 'setting-cloud');
        await tester.tap(find.byKey(const Key('cloud-agree')));
        await tester.pumpAndSettle();
        expect(api.sets, isEmpty);
        expect(find.textContaining('Текст согласия изменился'), findsOneWidget);
      },
    );

    testWidgets('читается как переключатель', (tester) async {
      final handle = tester.ensureSemantics();
      final api = SettingsFixture(initial: consentOn);
      await openSettings(tester, settingsApi: api);
      await tester.ensureVisible(find.byKey(const Key('setting-cloud')));
      final node = tester.getSemantics(find.byKey(const Key('setting-cloud')));
      expect(node.label, contains('Свободные вопросы (облако)'));
      handle.dispose();
    });
  });

  group('ConsentCubit', () {
    test('закрытие доступа не рисует ошибку и не меняет состояние', () async {
      final api = SettingsFixture()
        ..loadThrows(const ApiSubscriptionInactive());
      final c = ConsentCubit(api.api);
      addTearDown(c.close);
      await c.load();
      expect(c.state.status, ConsentStatus.loading);
      expect(c.state.notice, isNull);
    });

    test('запись при закрытом доступе ничего не показывает', () async {
      final api = SettingsFixture();
      final c = ConsentCubit(api.api);
      addTearDown(c.close);
      await c.load();
      api.setThrows(const ApiUnauthorized());
      await c.set(true);
      expect(c.state.busy, isFalse);
      expect(c.state.notice, isNull);
      expect(c.state.consent, consentOff);
    });

    test('повторное нажатие во время записи игнорируется', () async {
      final api = SettingsFixture();
      final c = ConsentCubit(api.api);
      addTearDown(c.close);
      await c.load();
      final a = c.set(true);
      await c.set(true);
      await a;
      expect(api.sets, [true]);
    });
  });

  group('поддержка', () {
    testWidgets(
      'значение строки — контакт из профиля, лист показывает выделяемый текст',
      (tester) async {
        final f = AuthFixture()
          ..meReturns(profileWith(SubscriptionStatus.active));
        await openSettings(tester, auth: f);
        await tester.ensureVisible(find.byKey(const Key('setting-support')));
        expect(
          find.descendant(
            of: find.byKey(const Key('setting-support')),
            matching: find.text('@support_example'),
          ),
          findsOneWidget,
        );
        await tapRow(tester, 'setting-support');
        expect(find.byKey(const Key('support-sheet')), findsOneWidget);
        expect(find.byKey(const Key('support-contact')), findsOneWidget);
      },
    );

    testWidgets('без контакта: «не указана» и пояснение', (tester) async {
      final f = AuthFixture()..meReturns(testProfile);
      await openSettings(tester, auth: f);
      await tester.ensureVisible(find.byKey(const Key('setting-support')));
      expect(find.text('не указана'), findsOneWidget);
      await tapRow(tester, 'setting-support');
      expect(find.text('Контакт поддержки пока не указан.'), findsOneWidget);
    });
  });
}
