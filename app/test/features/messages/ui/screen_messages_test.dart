import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/messages/data/messages_models.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/auth_fixture.dart';
import '../../../support/roboto.dart';
import '../../../support/tax_fixture.dart';

Future<TaxFixture> open(
  WidgetTester t, {
  void Function(TaxFixture f)? setup,
  SettingsCubit? settings,
}) async {
  final f = TaxFixture();
  setup?.call(f);
  await pumpShell(
    t,
    authFixture: AuthFixture(hasTaxProfile: true),
    tax: f.api,
    messages: f.messages,
    settings: settings,
  );
  await openTab(t, 'Ещё');
  final row = find.byKey(const Key('open-tax'));
  await t.ensureVisible(row);
  await t.tap(row);
  await t.pumpAndSettle();
  return f;
}

Future<void> reveal(WidgetTester t, Finder f) async {
  await t.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadRoboto);

  testWidgets('три сообщения и «Ещё 2»: по нажатию приходят все пять', (
    t,
  ) async {
    final f = await open(t);
    await reveal(t, find.byKey(const Key('screen-messages')));
    expect(find.byKey(const Key('message-tax.0||year')), findsOneWidget);
    expect(find.byKey(const Key('message-tax.2||year')), findsOneWidget);
    expect(find.byKey(const Key('message-tax.3||year')), findsNothing);
    expect(find.text('Ещё 2 сообщения'), findsOneWidget);
    expect(f.messageCalls.last, ('tax', null, false));
    await t.tap(find.byKey(const Key('messages-more')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('message-tax.4||year')), findsOneWidget);
    expect(find.byKey(const Key('messages-more')), findsNothing);
    expect(f.messageCalls.last, ('tax', null, true));
  });

  testWidgets('важность: у первого «Внимание», у остальных «К сведению»', (
    t,
  ) async {
    await open(t);
    await reveal(t, find.byKey(const Key('screen-messages')));
    expect(find.text('Внимание'), findsOneWidget);
    expect(find.text('К сведению'), findsNWidgets(2));
  });

  testWidgets('пустой ответ и сбой: карточки нет, заглушки нет', (t) async {
    await open(
      t,
      setup: (f) => when(
        () => f.messages.screen(
          any(),
          period: any(named: 'period'),
          all: any(named: 'all'),
        ),
      ).thenAnswer((_) async => const ScreenMessages(items: [], more: 0)),
    );
    expect(find.byKey(const Key('screen-messages')), findsNothing);
    expect(find.text('К проверке у бухгалтера'), findsNothing);
  });

  testWidgets(
    'сбой запроса сообщений: карточки нет, остальной экран на месте',
    (t) async {
      await open(
        t,
        setup: (f) => when(
          () => f.messages.screen(
            any(),
            period: any(named: 'period'),
            all: any(named: 'all'),
          ),
        ).thenAnswer((_) async => throw Exception('нет связи')),
      );
      expect(find.byKey(const Key('screen-messages')), findsNothing);
      expect(find.text('Оценка за год'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    '«Скрывать суммы»: сумма в сообщении заменена, слов не потеряно',
    (t) async {
      await open(
        t,
        settings: SettingsCubit(
          MemorySettingsStore(),
          const AppSettings(hideAmounts: true),
        ),
      );
      await reveal(t, find.byKey(const Key('screen-messages')));
      expect(find.textContaining('50 000'), findsNothing);
      expect(find.textContaining('Платежи без категории на'), findsOneWidget);
    },
  );

  testWidgets(
    'период «Расчёта УСН»: смена периода запрашивает сообщения периода заново',
    (t) async {
      final f = await open(t);
      final usn = find.byKey(const Key('tax-period-year'));
      await reveal(t, usn);
      await t.tap(usn);
      await t.pumpAndSettle();
      await reveal(t, find.byKey(const Key('option-tax-usn-q1')));
      await t.tap(find.byKey(const Key('option-tax-usn-q1')));
      await t.pumpAndSettle();
      expect(f.messageCalls.last, ('tax_usn', 'q1', false));
    },
  );
}
