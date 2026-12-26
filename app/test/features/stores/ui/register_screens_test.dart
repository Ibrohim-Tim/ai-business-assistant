import 'package:app/app/router.dart' show storePath, storesPath;
import 'package:app/app/ui/detail_page.dart' show DetailValueRow;
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/format/money.dart';
import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/stores/data/stores_models.dart';
import 'package:app/features/stores/ui/register_cards.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/roboto.dart';
import '../../../support/stores_fixture.dart';

// Выручка по кассе ОФД на экранах «Магазины» и «Магазин» (шаг S5 плана shift-revenue.md): крупно по кассе, выручка по продажам второй строкой,
// наличные и безналичные видны, число чеков и смен не показывается, месяц без товарных продаж помечен. Данные выдуманные.

const nb = '\u{A0}';

Future<StoresFixture> open(
  WidgetTester t,
  String path, {
  bool withRegister = true,
  Size size = const Size(402, 874),
  Brightness? brightness,
  bool hideAmounts = false,
}) async {
  if (brightness != null) {
    t.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
  }
  final sc = StoreScope();
  final f = StoresFixture(
    scope: sc,
    sales: true,
    withRegister: withRegister,
    withMargin: true,
  );
  await pumpShell(
    t,
    size: size,
    stores: f.api,
    storeScope: sc,
    settings: hideAmounts
        ? SettingsCubit(
            MemorySettingsStore(),
            const AppSettings(hideAmounts: true),
          )
        : null,
  );
  await openTab(t, 'Ещё');
  GoRouter.of(t.element(find.byType(Scaffold).first)).go(path);
  await t.pumpAndSettle();
  return f;
}

DetailValueRow rowByKey(WidgetTester t, String key) =>
    t.widget<DetailValueRow>(find.byKey(Key(key)));

Future<void> showKey(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  await t.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
  await t.pumpAndSettle();
}

String rub(int kopecks) => formatWholeRubles(kopecks);

void main() {
  setUpAll(loadRoboto);

  group('разбор ответа', () {
    test('выручка по кассе у строки, итога, месяца и карточки', () {
      final o = StoresOverview.fromJson(
        asSalesJson(overviewJson('year'), withRegister: true),
      );
      expect(o.stores[0].register?.total, 620000000);
      expect(o.stores[0].register?.cash, 380000000);
      expect(o.stores[0].register?.card, 240000000);
      expect(o.stores[0].register?.salesMissing, isFalse);
      expect(o.stores[0].register?.dataUntil, isNull);
      expect(o.stores[1].register?.salesMissing, isTrue);
      expect(o.stores[1].register?.dataUntil?.day, 25);
      expect(o.register?.total, 870000000);
      expect(o.months.first.parts.first.register, 60000000);
      expect(o.months.first.parts.last.register, 0);
      final c = StoreCard.fromJson(
        asSalesJson(storeJson(s1Id, 'year'), withRegister: true),
      );
      expect(c.register?.total, 620000000);
      expect(c.registerMonths.map((m) => m.month), ['2026-05', '2026-06']);
      expect(c.registerMonths.last.salesMissing, isTrue);
      expect(c.registerMonths.first.salesMissing, isFalse);
    });

    test('без выручки по кассе всё пусто, незнакомые поля не мешают', () {
      final o = StoresOverview.fromJson(asSalesJson(overviewJson('year')));
      expect(o.register, isNull);
      expect(o.stores.every((s) => s.register == null), isTrue);
      expect(o.months.first.parts.first.register, 0);
      final c = StoreCard.fromJson(asSalesJson(storeJson(s1Id, 'year')));
      expect(c.register, isNull);
      expect(c.registerMonths, isEmpty);
      final extra = StoresOverview.fromJson({
        ...asSalesJson(overviewJson('year'), withRegister: true),
        'register': {
          'cash_kopecks': 1,
          'card_kopecks': 2,
          'total_kopecks': 3,
          'receipts': 9,
          'новое': 'поле',
        },
      });
      expect(extra.register?.total, 3);
    });
  });

  group('«Магазины» с выручкой по кассе', () {
    testWidgets('крупно выручка по кассе, ниже по продажам', (t) async {
      await open(t, storesPath);
      final s1 = rowByKey(t, 'store-S1');
      expect(s1.value, rub(620000000));
      expect(s1.notes, [
        'Работает',
        'Наличные ${rub(380000000)}, безналичные ${rub(240000000)}',
        'Выручка по продажам ${rub(600000000)}',
      ]);
    });

    testWidgets('у магазина без товарных продаж пометка и «данные кассы до»', (
      t,
    ) async {
      await open(t, storesPath);
      final s2 = rowByKey(t, 'store-S2');
      expect(s2.value, rub(250000000));
      expect(s2.notes, contains(noSalesNote));
      expect(s2.notes, contains('Данные кассы до 25$nbиюня${nb}2026'));
      expect(
        s2.notes.any((n) => n.startsWith('Выручка по продажам')),
        isFalse,
        reason: 'у магазина без товарных продаж второй строки с суммой нет',
      );
      expect(s2.notes, contains('Данные до 20$nbиюня${nb}2026'));
    });

    testWidgets('итог: выручка по кассе и выручка по продажам отдельно', (
      t,
    ) async {
      await open(t, storesPath);
      await showKey(t, 'stores-total-register');
      final total = rowByKey(t, 'stores-total-register');
      expect(total.label, registerLabel);
      expect(total.value, rub(870000000));
      expect(total.notes, [
        'Наличные ${rub(530000000)}, безналичные ${rub(340000000)}',
      ]);
      expect(find.text('Выручка по продажам'), findsOneWidget);
      expect(find.text('Выручка'), findsNothing);
    });

    testWidgets('числа чеков и смен на экране нет', (t) async {
      await open(t, storesPath);
      expect(find.textContaining('чек'), findsNothing);
      expect(find.textContaining('смен'), findsNothing);
    });

    testWidgets('без выручки по кассе экран прежний', (t) async {
      await open(t, storesPath, withRegister: false);
      expect(find.byKey(const Key('stores-total-register')), findsNothing);
      final s1 = rowByKey(t, 'store-S1');
      expect(s1.value, rub(600000000));
      expect(s1.notes, ['Работает']);
      expect(find.text('Выручка'), findsWidgets);
      expect(find.text(noSalesNote), findsNothing);
    });

    testWidgets('«Скрывать суммы» закрывает суммы кассы', (t) async {
      await open(t, storesPath, hideAmounts: true);
      final s1 = rowByKey(t, 'store-S1');
      expect(s1.value, '•••');
      expect(
        s1.notes.every((n) => !n.contains('₽')),
        isTrue,
        reason: '${s1.notes}',
      );
      expect(s1.notes[1], 'Наличные •••, безналичные •••');
      await showKey(t, 'stores-total-register');
      expect(rowByKey(t, 'stores-total-register').value, '•••');
    });

    for (final size in [
      const Size(320, 800),
      const Size(390, 844),
      const Size(430, 932),
    ]) {
      for (final b in [Brightness.light, Brightness.dark]) {
        testWidgets('${size.width.toInt()} pt, $b', (t) async {
          await open(t, storesPath, size: size, brightness: b);
          expect(t.takeException(), isNull);
          expect(find.byKey(const Key('store-S1')), findsOneWidget);
        });
      }
    }
  });

  group('«Магазин» с выручкой по кассе', () {
    testWidgets('строка кассы крупно, продажи второй строкой', (t) async {
      await open(t, '$storePath?id=$s1Id');
      final r = rowByKey(t, 'store-register');
      expect(r.label, registerLabel);
      expect(r.value, rub(620000000));
      expect(r.notes, [
        'Наличные ${rub(380000000)}, безналичные ${rub(240000000)}',
      ]);
      expect(find.text('Выручка по продажам'), findsOneWidget);
      expect(find.text('Выручка'), findsNothing);
    });

    testWidgets('магазин без товарных продаж: пометка и срок кассы', (t) async {
      await open(t, '$storePath?id=$s2Id');
      final r = rowByKey(t, 'store-register');
      expect(r.notes, contains(noSalesNote));
      expect(r.notes, contains('Данные кассы до 25$nbиюня${nb}2026'));
    });

    testWidgets('месяцы кассы: новые сверху, месяц без продаж помечен', (
      t,
    ) async {
      await open(t, '$storePath?id=$s1Id');
      await showKey(t, 'register-month-2026-06');
      final jun = rowByKey(t, 'register-month-2026-06');
      expect(jun.label, 'Июнь 2026');
      expect(jun.value, rub(270000000));
      expect(jun.notes, [
        'Наличные ${rub(200000000)}, безналичные ${rub(70000000)}',
        noSalesNote,
      ]);
      final may = rowByKey(t, 'register-month-2026-05');
      expect(may.label, 'Май 2026');
      expect(may.notes, [
        'Наличные ${rub(100000000)}, безналичные ${rub(50000000)}',
      ]);
      expect(
        t.getTopLeft(find.byKey(const Key('register-month-2026-06'))).dy,
        lessThan(
          t.getTopLeft(find.byKey(const Key('register-month-2026-05'))).dy,
        ),
      );
      expect(find.byKey(const Key('register-note')), findsOneWidget);
      expect(find.text(registerNote), findsOneWidget);
    });

    testWidgets('без выручки по кассе блоков кассы нет', (t) async {
      await open(t, '$storePath?id=$s1Id', withRegister: false);
      expect(find.byKey(const Key('store-register')), findsNothing);
      expect(find.byKey(const Key('register-note')), findsNothing);
      expect(find.text('Выручка'), findsOneWidget);
    });

    testWidgets('«Скрывать суммы» закрывает месяцы кассы', (t) async {
      await open(t, '$storePath?id=$s1Id', hideAmounts: true);
      await showKey(t, 'register-month-2026-06');
      final jun = rowByKey(t, 'register-month-2026-06');
      expect(jun.value, '•••');
      expect(jun.notes[0], 'Наличные •••, безналичные •••');
    });

    for (final b in [Brightness.light, Brightness.dark]) {
      testWidgets('карточка, $b, 320 pt', (t) async {
        await open(
          t,
          '$storePath?id=$s2Id',
          size: const Size(320, 800),
          brightness: b,
        );
        expect(t.takeException(), isNull);
        await showKey(t, 'register-month-2026-06');
        expect(t.takeException(), isNull);
      });
    }
  });

  test('точные тексты (решения владельца 2026-12-26)', () {
    expect(registerLabel, 'Выручка по кассе (ОФД)');
    expect(noSalesNote, 'Товарных продаж нет, прибыль не считается');
    expect(
      registerNote,
      'Выручка по кассе ОФД это смены связанных касс, не товарные продажи: себестоимости по ним нет. Две выручки не складываются.',
    );
    expect(
      registerUntilNote(CalendarDate(2026, 6, 25)),
      'Данные кассы до 25$nbиюня${nb}2026',
    );
  });

  test(
    'недостающие поля не придумываются: подписи «продаж нет» нет без поля',
    () {
      final v = RegisterView.fromJson({'cash_kopecks': 1});
      expect(v.salesMissing, isFalse);
      expect(v.cash, 1);
      expect(v.card, 0);
      expect(v.total, 0);
      expect(v.dataUntil, isNull);
      final m = RegisterMonth.fromJson({'month': '2026-05'});
      expect(m.salesMissing, isFalse);
      expect(m.total, 0);
    },
  );

  testWidgets('карточка месяцев кассы без месяцев ничего не рисует', (t) async {
    final card = StoreCard.fromJson(asSalesJson(storeJson(s1Id, 'year')));
    expect(card.registerMonths, isEmpty);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RegisterMonthsCard(data: card)),
      ),
    );
    expect(find.byType(SizedBox), findsOneWidget);
    expect(find.text('Выручка по кассе по месяцам'), findsNothing);
    expect(find.byKey(const Key('register-note')), findsNothing);
  });

  test('название месяца кассы', () {
    expect(registerMonthTitle('2026-01'), 'Январь 2026');
    expect(registerMonthTitle('2026-12'), 'Декабрь 2026');
    expect(registerMonthTitle('2026-13'), '2026-13');
    expect(registerMonthTitle('мусор'), 'мусор');
    expect(registerMonthTitle('2026-00'), '2026-00');
  });
}
