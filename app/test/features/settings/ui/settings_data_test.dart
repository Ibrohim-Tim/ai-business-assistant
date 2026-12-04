import 'package:app/core/network/api_error.dart';
import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/auth/bloc/auth_state.dart';
import 'package:app/features/auth/data/auth_api.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/auth_fixture.dart';
import '../../../support/roboto.dart';
import '../../../support/settings_fixture.dart';
import 'settings_screen_test.dart' show openSettings, revealSetting;

// Раздел «Данные» настроек (этап S3): срок оплаты по умолчанию для поставщиков и покупателей (серверная настройка клиента) и
// сортировка списков (устройство).

Future<void> openRow(WidgetTester tester, String key) async {
  await revealSetting(tester, key);
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

Finder rowValue(String key, String text) =>
    find.descendant(of: find.byKey(Key(key)), matching: find.text(text));

void main() {
  setUpAll(loadRoboto);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('срок оплаты', () {
    testWidgets('значения из профиля: по умолчанию 14 и 14', (tester) async {
      await openSettings(tester, settingsApi: SettingsFixture());
      await revealSetting(tester, 'setting-term-suppliers');
      expect(rowValue('setting-term-suppliers', '14 дней'), findsOneWidget);
      expect(rowValue('setting-term-customers', '14 дней'), findsOneWidget);
    });

    testWidgets('профиль с другими сроками показывает их', (tester) async {
      final auth = AuthFixture()
        ..meReturns(
          const ClientProfile(
            name: 'ООО Ромашка',
            industry: 'Розница',
            settings: ClientSettings(
              paymentTermSuppliersDays: 30,
              paymentTermCustomersDays: 1,
            ),
          ),
        );
      await openSettings(tester, auth: auth, settingsApi: SettingsFixture());
      await revealSetting(tester, 'setting-term-suppliers');
      expect(rowValue('setting-term-suppliers', '30 дней'), findsOneWidget);
      expect(rowValue('setting-term-customers', '1 день'), findsOneWidget);
    });

    testWidgets(
      'выбор значения уходит на сервер только по своей стороне, строка и профиль обновляются',
      (tester) async {
        final api = SettingsFixture();
        await openSettings(tester, settingsApi: api);
        await openRow(tester, 'setting-term-suppliers');
        expect(
          find.textContaining(
            'Нужен там, где срок оплаты по договору неизвестен',
          ),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('term-suppliers-45')));
        await tester.pumpAndSettle();
        expect(api.terms, [(45, null)]);
        expect(rowValue('setting-term-suppliers', '45 дней'), findsOneWidget);
        expect(rowValue('setting-term-customers', '14 дней'), findsOneWidget);
        await openRow(tester, 'setting-term-customers');
        await tester.tap(find.byKey(const Key('term-customers-0')));
        await tester.pumpAndSettle();
        expect(api.terms.last, (null, 0));
        expect(rowValue('setting-term-customers', '0 дней'), findsOneWidget);
      },
    );

    testWidgets(
      'лист предлагает значения закрытого списка и текущее, если оно другое',
      (tester) async {
        final auth = AuthFixture()
          ..meReturns(
            const ClientProfile(
              name: 'ООО Ромашка',
              industry: 'Розница',
              settings: ClientSettings(
                paymentTermSuppliersDays: 21,
                paymentTermCustomersDays: 14,
              ),
            ),
          );
        await openSettings(tester, auth: auth, settingsApi: SettingsFixture());
        await openRow(tester, 'setting-term-suppliers');
        for (final d in [0, 7, 14, 21, 30, 45, 60, 90, 120]) {
          expect(
            find.byKey(Key('term-suppliers-$d')),
            findsOneWidget,
            reason: '$d',
          );
        }
        expect(
          find.descendant(
            of: find.byKey(const Key('term-suppliers-21')),
            matching: find.byIcon(Icons.check_rounded),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('то же значение ничего не отправляет', (tester) async {
      final api = SettingsFixture();
      await openSettings(tester, settingsApi: api);
      await openRow(tester, 'setting-term-customers');
      await tester.tap(find.byKey(const Key('term-customers-14')));
      await tester.pumpAndSettle();
      expect(api.terms, isEmpty);
    });

    testWidgets('сбой сохранения: сообщение, прежнее значение', (tester) async {
      final api = SettingsFixture()..termsThrow(const ApiNetworkError());
      await openSettings(tester, settingsApi: api);
      await openRow(tester, 'setting-term-suppliers');
      await tester.tap(find.byKey(const Key('term-suppliers-30')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Не удалось сохранить срок оплаты. Проверьте связь и повторите.',
        ),
        findsOneWidget,
      );
      expect(rowValue('setting-term-suppliers', '14 дней'), findsOneWidget);
    });

    testWidgets('без api в сборке: пояснение, значение не меняется', (
      tester,
    ) async {
      await openSettings(tester);
      await openRow(tester, 'setting-term-customers');
      await tester.tap(find.byKey(const Key('term-customers-30')));
      await tester.pumpAndSettle();
      expect(
        find.text('Срок оплаты недоступен в этой сборке.'),
        findsOneWidget,
      );
      expect(rowValue('setting-term-customers', '14 дней'), findsOneWidget);
    });

    testWidgets('закрытие доступа при записи: ошибки нет', (tester) async {
      final api = SettingsFixture()
        ..termsThrow(const ApiSubscriptionInactive());
      await openSettings(tester, settingsApi: api);
      await openRow(tester, 'setting-term-suppliers');
      await tester.tap(find.byKey(const Key('term-suppliers-30')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Не удалось сохранить срок оплаты. Проверьте связь и повторите.',
        ),
        findsNothing,
      );
    });

    testWidgets('читается «подпись, значение»; цель нажатия не меньше 44 pt', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await openSettings(tester, settingsApi: SettingsFixture());
      await revealSetting(tester, 'setting-term-suppliers');
      expect(
        tester
            .getSemantics(find.byKey(const Key('setting-term-suppliers')))
            .label,
        'Срок оплаты: поставщики, 14 дней',
      );
      expect(
        tester.getSize(find.byKey(const Key('setting-term-suppliers'))).height,
        greaterThanOrEqualTo(44),
      );
      handle.dispose();
    });

    testWidgets('поиск: «срок», «отсрочка», «дебиторка» находят строки', (
      tester,
    ) async {
      await openSettings(tester);
      await tester.enterText(
        find.byKey(const Key('settings-search')),
        'отсрочка',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('setting-term-suppliers')), findsOneWidget);
      expect(find.byKey(const Key('setting-term-customers')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('settings-search')),
        'дебиторка',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('setting-term-customers')), findsOneWidget);
      expect(find.byKey(const Key('setting-term-suppliers')), findsNothing);
    });
  });

  group('сортировка списков', () {
    testWidgets('по умолчанию «По сумме»; выбор сохраняется на устройстве', (
      tester,
    ) async {
      final store = MemorySettingsStore();
      await openSettings(tester, settings: SettingsCubit(store));
      await revealSetting(tester, 'setting-list-sort');
      expect(rowValue('setting-list-sort', 'По сумме'), findsOneWidget);
      await openRow(tester, 'setting-list-sort');
      await tester.tap(find.byKey(const Key('list-sort-date')));
      await tester.pumpAndSettle();
      expect(rowValue('setting-list-sort', 'По дате'), findsOneWidget);
      expect((await store.read()).listSort, ListSortChoice.date);
    });

    testWidgets('запомненное значение показывается при открытии', (
      tester,
    ) async {
      final settings = SettingsCubit(
        MemorySettingsStore(),
        const AppSettings(listSort: ListSortChoice.name),
      );
      await openSettings(tester, settings: settings);
      await revealSetting(tester, 'setting-list-sort');
      expect(rowValue('setting-list-sort', 'По имени'), findsOneWidget);
    });
  });

  group('AuthCubit.applyClientSettings', () {
    test('обновляет настройки профиля, остальное не меняет, повтор не шлёт состояние', () async {
      final f = AuthFixture(faceId: false);
      final c = f.cubit();
      addTearDown(c.close);
      await c.start();
      await c.submitPin(testPin);
      final before = (c.state as AuthAuthenticated).profile;
      final states = <AuthState>[];
      final sub = c.stream.listen(states.add);
      addTearDown(sub.cancel);
      c.applyClientSettings(const ClientSettings(paymentTermSuppliersDays: 30));
      final after = (c.state as AuthAuthenticated).profile;
      expect(after.settings.paymentTermSuppliersDays, 30);
      expect(after.name, before.name);
      expect(after.subscription, before.subscription);
      c.applyClientSettings(const ClientSettings(paymentTermSuppliersDays: 30));
      await Future<void>.delayed(Duration.zero);
      expect(states, hasLength(1));
    });

    test('вне сессии ничего не делает', () async {
      final f = AuthFixture(faceId: false);
      final c = f.cubit();
      addTearDown(c.close);
      await c.start();
      expect(c.state, isA<AuthLocked>());
      c.applyClientSettings(const ClientSettings(paymentTermSuppliersDays: 30));
      expect(c.state, isA<AuthLocked>());
    });
  });
}
