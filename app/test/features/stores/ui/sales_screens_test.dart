import 'package:app/app/router.dart' show morePath, storePath, storesPath;
import 'package:app/app/ui/detail_page.dart' show DetailValueRow;
import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/stores/data/stores_models.dart';
import 'package:app/features/stores/ui/store_filter.dart'
    show TestBadge, salesNote, testLabel, testNote;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/roboto.dart';
import '../../../support/stores_fixture.dart';

// Экраны «Магазины» и «Магазин» у клиента, чья выручка по магазинам взята из продаж баз (`method = sales`): только выручка и валовая
// прибыль, подпись способа, «данные до …», без расходов, прибыли, сотрудников, склада и офиса. Данные выдуманные.

const nb = '\u{A0}';

Future<StoresFixture> open(
  WidgetTester t,
  String path, {
  bool sales = true,
  Size size = const Size(402, 874),
  Brightness? brightness,
  bool hideAmounts = false,
}) async {
  if (brightness != null) {
    t.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
  }
  final sc = StoreScope();
  final f = StoresFixture(scope: sc, sales: sales, withMargin: true);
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
  if (path != morePath) {
    GoRouter.of(t.element(find.byType(Scaffold).first)).go(path);
    await t.pumpAndSettle();
  }
  return f;
}

DetailValueRow rowByKey(WidgetTester t, String key) =>
    t.widget<DetailValueRow>(find.byKey(Key(key)));

Future<void> showKey(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  await t.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
  await t.pumpAndSettle();
}

const salesNoteText =
    'Выручка по продажам магазинов из их учётных баз, а не по деньгам на счёте.';

void main() {
  setUpAll(loadRoboto);

  group('разбор ответа', () {
    test('способ «sales» читается, всё остальное это разбивка правилом', () {
      final base = overviewJson('year');
      expect(StoresOverview.fromJson(base).salesBased, isFalse);
      expect(
        StoresOverview.fromJson({...base, 'method': 'sales'}).salesBased,
        isTrue,
      );
      expect(
        StoresOverview.fromJson({...base, 'method': 'новый'}).salesBased,
        isFalse,
      );
      expect(
        StoresOverview.fromJson({...base, 'method': null}).salesBased,
        isFalse,
      );
      expect(
        Dimensions.fromJson({...dimensionsJson(), 'method': 'sales'})
            .salesBased,
        isTrue,
      );
      expect(Dimensions.fromJson(dimensionsJson()).salesBased, isFalse);
      expect(const Dimensions.empty().salesBased, isFalse);
    });

    test('«данные до» у строки и у карточки', () {
      final o = StoresOverview.fromJson(asSalesJson(overviewJson('year')));
      expect(o.stores[0].dataUntil, isNull);
      expect(o.stores[1].dataUntil?.day, 20);
      expect(o.stores[1].dataUntil?.month, 6);
      final c = StoreCard.fromJson(asSalesJson(storeJson(s2Id, 'year')));
      expect(c.salesBased, isTrue);
      expect(c.dataUntil?.month, 6);
      expect(StoreCard.fromJson(storeJson(s2Id, 'year')).dataUntil, isNull);
    });
  });

  group('«Магазины» при продажах', () {
    testWidgets('подпись способа вместо «тест», без расходов и прибыли', (
      t,
    ) async {
      await open(t, storesPath);
      expect(find.text(salesNote), findsWidgets);
      expect(find.text(testNote), findsNothing);
      expect(find.byType(TestBadge), findsNothing);
      for (final code in ['S1', 'S2']) {
        final row = rowByKey(t, 'store-$code');
        expect(
          row.notes.any(
            (n) =>
                n.contains('Расходы') ||
                n.contains('Прибыль') ||
                n.contains('сотрудников') ||
                n == testLabel,
          ),
          isFalse,
          reason: '$code: ${row.notes}',
        );
      }
      expect(find.text('Склад и офис'), findsNothing);
      expect(find.text('Расходы'), findsNothing);
      expect(find.text('Прибыль'), findsNothing);
      expect(find.text('Итог по магазинам'), findsOneWidget);
      expect(find.text('Выручка'), findsWidgets);
    });

    testWidgets('точный текст подписи способа', (t) async {
      await open(t, storesPath);
      expect(salesNote, salesNoteText);
      expect(find.text(salesNoteText), findsWidgets);
    });

    testWidgets('валовая прибыль по магазинам без метки «тест»', (t) async {
      await open(t, storesPath);
      await showKey(t, 'margin-S1');
      expect(rowByKey(t, 'margin-S1').notes.contains(testLabel), isFalse);
    });

    testWidgets(
      '«данные до …» только у магазина, у которого они кончились раньше',
      (t) async {
        await open(t, storesPath);
        expect(rowByKey(t, 'store-S1').notes, ['Работает']);
        final s2 = rowByKey(t, 'store-S2').notes;
        expect(s2.last, 'Данные до 20$nbиюня${nb}2026');
        expect(s2.first, startsWith('Закрыт'));
      },
    );

    for (final size in [
      const Size(320, 800),
      const Size(390, 844),
      const Size(430, 932),
    ]) {
      for (final b in [Brightness.light, Brightness.dark]) {
        for (final hide in [false, true]) {
          testWidgets('${size.width.toInt()} pt, $b, суммы скрыты: $hide', (
            t,
          ) async {
            await open(
              t,
              storesPath,
              size: size,
              brightness: b,
              hideAmounts: hide,
            );
            expect(t.takeException(), isNull);
            expect(find.text(salesNote), findsWidgets);
            expect(find.byType(TestBadge), findsNothing);
          });
        }
      }
    }

    testWidgets('у клиента с разбивкой правилом всё прежнее', (t) async {
      await open(t, storesPath, sales: false);
      expect(find.text(testNote), findsWidgets);
      expect(find.text(salesNote), findsNothing);
      expect(find.text('Склад и офис'), findsOneWidget);
      expect(find.text('Итог по компании'), findsOneWidget);
      expect(rowByKey(t, 'store-S1').notes.last, testLabel);
    });
  });

  group('«Магазин» при продажах', () {
    testWidgets('только выручка и валовая прибыль, подпись способа', (t) async {
      await open(t, '$storePath?id=$s1Id');
      expect(find.byKey(const Key('sales-note')), findsOneWidget);
      expect(find.byType(TestBadge), findsNothing);
      expect(find.text('Расходы'), findsNothing);
      expect(find.text('Прибыль'), findsNothing);
      expect(find.text('Сотрудников'), findsNothing);
      expect(find.text('Расходы по статьям'), findsNothing);
      expect(find.text('Сравнение'), findsNothing);
      expect(find.text('Выручка'), findsOneWidget);
      expect(find.text('Валовая прибыль'), findsWidgets);
      expect(find.textContaining('м²'), findsNothing);
    });

    testWidgets('под валовой прибылью магазина подпись способа, не «тест»', (
      t,
    ) async {
      await open(t, '$storePath?id=$s1Id');
      await showKey(t, 'margin-profit');
      await t.scrollUntilVisible(
        find.text(salesNoteText).last,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(salesNoteText), findsNWidgets(2));
      expect(find.text(testNote), findsNothing);
    });

    testWidgets('у магазина с короткими данными есть «данные до …»', (t) async {
      await open(t, '$storePath?id=$s2Id');
      expect(rowByKey(t, 'margin-revenue').value, isNotEmpty);
      expect(find.text('Данные до 20$nbиюня${nb}2026'), findsOneWidget);
    });

    testWidgets('у клиента с разбивкой правилом всё прежнее', (t) async {
      await open(t, '$storePath?id=$s1Id', sales: false);
      expect(find.byType(TestBadge), findsOneWidget);
      expect(find.text('Расходы'), findsOneWidget);
      expect(find.text('Расходы по статьям'), findsOneWidget);
      expect(find.text('Сравнение'), findsOneWidget);
      expect(find.byKey(const Key('sales-note')), findsNothing);
    });
  });

  group('«Ещё»', () {
    testWidgets('при продажах строки «Сотрудники» нет, «Магазины» есть', (
      t,
    ) async {
      await open(t, morePath);
      expect(find.byKey(const Key('open-stores')), findsOneWidget);
      expect(find.byKey(const Key('open-employees')), findsNothing);
    });

    testWidgets('при разбивке правилом обе строки', (t) async {
      await open(t, morePath, sales: false);
      expect(find.byKey(const Key('open-stores')), findsOneWidget);
      expect(find.byKey(const Key('open-employees')), findsOneWidget);
    });
  });
}
