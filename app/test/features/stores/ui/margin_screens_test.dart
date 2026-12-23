import 'package:app/app/router.dart' show storePath, storesPath;
import 'package:app/app/ui/detail_page.dart' show DetailValueRow;
import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/settings/bloc/settings_cubit.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/stores/ui/margin_cards.dart';
import 'package:app/features/stores/ui/store_filter.dart' show testNote;
import 'package:app/features/stores/data/stores_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/roboto.dart';
import '../../../support/stores_fixture.dart';

// Блок «Валовая прибыль» на экранах «Магазины» и «Магазин» (docs/design/profit-margin.md). Числа выдуманные; проценты и находки приходят с
// сервера, приложение их только показывает.

const nb = '\u{A0}';
const minus = '\u{2212}';

Future<StoresFixture> open(
  WidgetTester t,
  String path, {
  bool withMargin = true,
  Size size = const Size(402, 874),
  Brightness? brightness,
  bool hideAmounts = false,
  StoreScope? scope,
  int cardNoCost = 12000000,
  Set<String> marginStores = const {},
}) async {
  if (brightness != null) {
    t.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
  }
  final sc = scope ?? StoreScope();
  final f = StoresFixture(
    scope: sc,
    withMargin: withMargin,
    cardNoCost: cardNoCost,
    marginStores: marginStores,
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

void main() {
  setUpAll(loadRoboto);

  group('«Магазины»: карточка «Валовая прибыль»', () {
    testWidgets(
      'строки магазинов: прибыль, проценты, продажи без себестоимости, находки, метка',
      (t) async {
        await open(t, storesPath);
        await showKey(t, 'margin-S1');
        final s1 = rowByKey(t, 'margin-S1');
        expect(s1.value, '2${nb}850${nb}000$nb₽');
        expect(s1.notes[0], 'Маржа 57,0%, наценка 132,6%');
        expect(
          s1.notes[1],
          'Продажи без себестоимости: 120${nb}000$nb₽ (не входят в прибыль)',
        );
        expect(
          s1.notes[2],
          'Себестоимость выше цены: 3 строки, на 12${nb}400$nb₽ (входят в прибыль)',
        );
        expect(s1.notes.last, 'тест');
        final s2 = rowByKey(t, 'margin-S2');
        expect(s2.value, '1${nb}500${nb}000$nb₽');
        expect(s2.notes[0], 'Маржа 50,0%, наценка 100,0%');
        // у S2 нет продаж без себестоимости: такой строки нет, находка идёт сразу после процентов
        expect(
          s2.notes[1],
          'Вероятная ошибка себестоимости: 1 строка (не входят в прибыль)',
        );
      },
    );

    testWidgets('итог по компании, подпись покрытия и объяснение расчёта', (
      t,
    ) async {
      await open(t, storesPath);
      await showKey(t, 'margin-total');
      final total = rowByKey(t, 'margin-total');
      expect(total.label, 'Итого по компании');
      expect(total.value, '4${nb}350${nb}000$nb₽');
      expect(total.notes[0], 'Маржа 54,4%, наценка 119,2%');
      expect(total.notes.where((n) => n == 'тест'), isEmpty);
      expect(
        find.text('Себестоимость есть за 1$nbянваря — 26$nbиюня 2026'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Валовая прибыль: выручка минус себестоимость'),
        findsOneWidget,
      );
    });

    testWidgets(
      'набор из одного магазина: «Итого по магазину», чужой строки нет',
      (t) async {
        final scope = StoreScope();
        scope.ids = {s1Id};
        await open(t, storesPath, scope: scope);
        await showKey(t, 'margin-total');
        expect(rowByKey(t, 'margin-total').label, 'Итого по магазину');
        expect(find.byKey(const Key('margin-S2')), findsNothing);
        expect(rowByKey(t, 'margin-total').value, '2${nb}850${nb}000$nb₽');
      },
    );

    testWidgets(
      'магазин без себестоимости в списке пропускается, итог остаётся',
      (t) async {
        await open(t, storesPath, marginStores: {s1Id});
        await showKey(t, 'margin-total');
        expect(t.takeException(), isNull);
        expect(find.byKey(const Key('margin-S1')), findsOneWidget);
        expect(find.byKey(const Key('margin-S2')), findsNothing);
        expect(rowByKey(t, 'margin-total').value, '2${nb}850${nb}000$nb₽');
      },
    );

    testWidgets('нет данных о себестоимости: карточки нет совсем', (t) async {
      await open(t, storesPath, withMargin: false);
      expect(find.text('Валовая прибыль'), findsNothing);
      expect(find.byKey(const Key('margin-total')), findsNothing);
      expect(find.byKey(const Key('margin-S1')), findsNothing);
      // остальные карточки на месте
      expect(find.text('Магазины за период'), findsOneWidget);
    });

    testWidgets(
      '«Скрывать суммы»: рубли скрыты, проценты и число строк видны',
      (t) async {
        await open(t, storesPath, hideAmounts: true);
        await showKey(t, 'margin-S1');
        final s1 = rowByKey(t, 'margin-S1');
        expect(s1.value, '•••');
        expect(s1.notes[0], 'Маржа 57,0%, наценка 132,6%');
        expect(s1.notes[1], contains('•••'));
        expect(s1.notes[2], contains('3 строки'));
        expect(s1.notes[2], contains('•••'));
        expect(s1.notes.join(), isNot(contains('₽')));
      },
    );

    for (final w in [320.0, 390.0, 430.0]) {
      for (final b in [Brightness.light, Brightness.dark]) {
        testWidgets('ширина ${w.toInt()}, тема ${b.name}: без переполнения', (
          t,
        ) async {
          await open(t, storesPath, size: Size(w, 874), brightness: b);
          await showKey(t, 'margin-total');
          expect(t.takeException(), isNull);
          expect(find.byKey(const Key('margin-S1')), findsOneWidget);
          final box = t.getRect(find.byKey(const Key('margin-total')));
          expect(box.left, greaterThanOrEqualTo(0));
          expect(box.right, lessThanOrEqualTo(w));
        });
      }
    }
  });

  group('«Магазин»: карточка «Валовая прибыль»', () {
    testWidgets('выручка, себестоимость, прибыль, проценты, без себестоимости', (
      t,
    ) async {
      await open(t, '$storePath?id=$s1Id');
      await showKey(t, 'margin-profit');
      expect(rowByKey(t, 'margin-revenue').value, '5${nb}000${nb}000$nb₽');
      expect(rowByKey(t, 'margin-cost').value, '2${nb}150${nb}000$nb₽');
      final profit = rowByKey(t, 'margin-profit');
      expect(profit.value, '2${nb}850${nb}000$nb₽');
      expect(profit.notes.single, 'Маржа 57,0%, наценка 132,6%');
      final noCost = rowByKey(t, 'margin-no-cost');
      expect(noCost.value, '120${nb}000$nb₽');
      expect(noCost.notes.single, 'Не входят в валовую прибыль');
      expect(
        find.text(
          'Себестоимость выше цены: 1 строка, на 2${nb}000$nb₽ (входят в прибыль)',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Себестоимость есть за 1$nbянваря — 26$nbиюня 2026'),
        findsOneWidget,
      );
    });

    testWidgets('месяцы: новые сверху, у каждого прибыль и проценты', (
      t,
    ) async {
      await open(t, '$storePath?id=$s1Id');
      await showKey(t, 'margin-month-2026-03');
      final march = rowByKey(t, 'margin-month-2026-03');
      final feb = rowByKey(t, 'margin-month-2026-02');
      expect(march.label, 'Март 2026');
      expect(march.value, '1${nb}750${nb}000$nb₽');
      expect(march.notes[0], 'Маржа 58,3%, наценка 140,0%');
      expect(feb.label, 'Февраль 2026');
      expect(feb.notes[0], 'Маржа 55,0%, наценка 122,2%');
      expect(
        t.getTopLeft(find.byKey(const Key('margin-month-2026-03'))).dy,
        lessThan(
          t.getTopLeft(find.byKey(const Key('margin-month-2026-02'))).dy,
        ),
      );
    });

    testWidgets('нет продаж без себестоимости: строки про них нет', (t) async {
      await open(t, '$storePath?id=$s1Id', cardNoCost: 0);
      await showKey(t, 'margin-profit');
      expect(find.byKey(const Key('margin-no-cost')), findsNothing);
      expect(find.text('Продажи без себестоимости'), findsNothing);
    });

    testWidgets('пометка «тест» стоит и у блока, и у сравнения', (t) async {
      await open(t, '$storePath?id=$s1Id');
      await showKey(t, 'margin-month-2026-02');
      expect(find.text(testNote), findsNWidgets(2));
    });

    testWidgets('без блока пометка «тест» одна, у сравнения', (t) async {
      await open(t, '$storePath?id=$s1Id', withMargin: false);
      await t.scrollUntilVisible(
        find.text(testNote),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(testNote), findsOneWidget);
    });

    testWidgets('у магазина без себестоимости карточки нет', (t) async {
      await open(t, '$storePath?id=$s1Id', withMargin: false);
      expect(find.byKey(const Key('margin-profit')), findsNothing);
      expect(find.text('Валовая прибыль'), findsNothing);
      expect(find.text('Расходы по статьям'), findsOneWidget);
    });

    testWidgets('«Скрывать суммы»: рубли скрыты, проценты видны', (t) async {
      await open(t, '$storePath?id=$s1Id', hideAmounts: true);
      await showKey(t, 'margin-profit');
      expect(rowByKey(t, 'margin-profit').value, '•••');
      expect(rowByKey(t, 'margin-revenue').value, '•••');
      expect(rowByKey(t, 'margin-profit').notes.single, contains('57,0%'));
      await showKey(t, 'margin-month-2026-03');
      expect(rowByKey(t, 'margin-month-2026-03').value, '•••');
    });

    for (final w in [320.0, 390.0, 430.0]) {
      for (final b in [Brightness.light, Brightness.dark]) {
        testWidgets('ширина ${w.toInt()}, тема ${b.name}: без переполнения', (
          t,
        ) async {
          await open(
            t,
            '$storePath?id=$s1Id',
            size: Size(w, 874),
            brightness: b,
          );
          await showKey(t, 'margin-month-2026-02');
          expect(t.takeException(), isNull);
          final box = t.getRect(find.byKey(const Key('margin-profit')));
          expect(box.left, greaterThanOrEqualTo(0));
          expect(box.right, lessThanOrEqualTo(w));
        });
      }
    }
  });

  group('находки', () {
    Future<List<String>> notes(
      WidgetTester t,
      List<Map<String, Object?>> findings,
    ) async {
      late List<String> out;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              out = marginFindingNotes(
                context,
                MarginView.fromJson({'findings': findings}),
              );
              return const SizedBox();
            },
          ),
        ),
      );
      return out;
    }

    testWidgets('известные виды: число строк по-русски и сумма', (t) async {
      final n = await notes(t, [
        {'kind': 'cost_above_price', 'lines': 1, 'amount_kopecks': 100},
        {'kind': 'cost_above_price', 'lines': 2, 'amount_kopecks': 100},
        {'kind': 'cost_above_price', 'lines': 5, 'amount_kopecks': 100},
        {'kind': 'cost_probable_error', 'lines': 21, 'amount_kopecks': 5},
      ]);
      expect(
        n[0],
        'Себестоимость выше цены: 1 строка, на 1$nb₽ (входят в прибыль)',
      );
      expect(
        n[1],
        'Себестоимость выше цены: 2 строки, на 1$nb₽ (входят в прибыль)',
      );
      expect(
        n[2],
        'Себестоимость выше цены: 5 строк, на 1$nb₽ (входят в прибыль)',
      );
      expect(
        n[3],
        'Вероятная ошибка себестоимости: 21 строка (не входят в прибыль)',
      );
    });

    testWidgets('незнакомый вид показывается общей строкой, не пропадает', (
      t,
    ) async {
      final n = await notes(t, [
        {'kind': 'новое_на_сервере', 'lines': 3, 'amount_kopecks': 0},
      ]);
      expect(n.single, 'Замечание по себестоимости: 3 строки');
    });

    testWidgets('нет находок: пусто', (t) async {
      expect(await notes(t, []), isEmpty);
    });
  });

  group('подписи', () {
    MarginView view({
      int? margin,
      int? markup,
      String? from,
      String? to,
      List<Map<String, Object?>> findings = const [],
    }) => MarginView.fromJson({
      'revenue_costed_kopecks': 1,
      'cost_kopecks': 1,
      'gross_profit_kopecks': 0,
      'margin_bps': margin,
      'markup_bps': markup,
      'no_cost_revenue_kopecks': 0,
      'suspect_revenue_kopecks': 0,
      'findings': findings,
      'from': from,
      'to': to,
    });

    test('покрытие: один год, разные годы, один день, нет дат', () {
      expect(
        marginCoverage(view(from: '2026-01-01', to: '2026-06-26')),
        'Себестоимость есть за 1$nbянваря — 26$nbиюня 2026',
      );
      expect(
        marginCoverage(view(from: '2025-11-03', to: '2026-02-05')),
        'Себестоимость есть за 3$nbноября 2025 — 5$nbфевраля 2026',
      );
      expect(
        marginCoverage(view(from: '2026-06-26', to: '2026-06-26')),
        'Себестоимость есть за 26$nbиюня 2026',
      );
      expect(marginCoverage(view()), '');
      expect(marginCoverage(view(from: '2026-01-01')), '');
    });

    test('проценты: есть, нет базы, отрицательная маржа', () {
      expect(
        marginPercents(view(margin: 5667, markup: 13077)),
        'Маржа 56,7%, наценка 130,8%',
      );
      expect(marginPercents(view()), 'Маржа нет данных, наценка нет данных');
      expect(
        marginPercents(view(margin: -250, markup: -240)),
        'Маржа ${minus}2,5%, наценка ${minus}2,4%',
      );
    });
  });
}
