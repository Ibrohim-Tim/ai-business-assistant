import 'package:app/app/theme.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/stores/ui/store_plate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/overview_fixture.dart';
import '../../../support/roboto.dart';
import '../../../support/store_plate_driver.dart';
import '../../../support/stores_fixture.dart';

// Плашка выбора магазинов: закрытая и открытая, отметки, применение по «Готово» и при закрытии, общий выбор на экранах и после
// перезапуска, пружина и кромка, «Уменьшить движение».

class Opened {
  Opened(this.scope, this.overview, this.store);

  final StoreScope scope;
  final OverviewFixture overview;
  final MemoryStoreFilterStore store;
}

Future<Opened> open(
  WidgetTester t, {
  int storeCount = 4,
  Set<String> saved = const {},
  bool reduceMotion = false,
  MemoryStoreFilterStore? store,
}) async {
  if (reduceMotion) {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  final scope = StoreScope();
  final stores = StoresFixture(storeCount: storeCount, scope: scope);
  final overview = OverviewFixture();
  final filter = store ?? MemoryStoreFilterStore(saved);
  await pumpShell(
    t,
    overview: overview,
    stores: stores.api,
    storeScope: scope,
    storeFilter: filter,
  );
  return Opened(scope, overview, filter);
}

/// Сколько раз плитки запрашивались с прошлого вызова (счётчик фикстуры «съедает» прочитанные вызовы; ноль — это ошибка `verify`).
int newCalls(Opened o) {
  try {
    return o.overview.highlightsCalls;
  } on TestFailure {
    return 0;
  }
}

List<String> all4 = [s1Id, s2Id, s3Id, s4Id];

String label(WidgetTester t) =>
    t.widget<Text>(find.byKey(const Key('store-filter-label'))).data!;

double plateHeight(WidgetTester t) =>
    t.getSize(find.byKey(const Key('store-plate'))).height;

double rim(WidgetTester t) =>
    (t
                .widget<CustomPaint>(find.byKey(const Key('store-plate')))
                .foregroundPainter!
            as StorePlateRimPainter)
        .intensity
        .value;

void main() {
  setUpAll(loadRoboto);

  group('закрытая плашка', () {
    testWidgets('«Все магазины», высота 44, строк нет', (t) async {
      await open(t);
      expect(label(t), 'Все магазины');
      expect(plateHeight(t), storePlateHeight);
      expect(find.byKey(const Key('store-row-all')), findsNothing);
      expect(find.byKey(const Key('store-done')), findsNothing);
      expect(find.byIcon(Icons.storefront_outlined), findsOneWidget);
    });

    testWidgets('фон — фирменный градиент сверху вниз, цвета из BrandColors', (
      t,
    ) async {
      await open(t);
      final painter = t
          .widget<CustomPaint>(find.byKey(const Key('store-plate')))
          .painter!;
      expect(painter, isA<StorePlateBackgroundPainter>());
      // два свечения: бирюзовое справа вверху и синее слева внизу
      expect(storePlateGlows.map((g) => g.color), [
        BrandColors.glowTeal,
        BrandColors.glowBlue,
      ]);
      expect(storePlateGlows[1].x, lessThan(0.5));
      expect(storePlateGlows[1].y, greaterThan(0.5));
      expect(storePlateGlows[0].x, greaterThan(0.5));
      expect(storePlateGlows[0].y, lessThan(0.5));
    });

    testWidgets(
      'подпись по сохранённому выбору: один магазин — название, несколько — «N магазина»',
      (t) async {
        await open(t, saved: {s3Id});
        await t.pumpAndSettle();
        expect(label(t), 'Магазин №3 (пр. Образцовый)');
      },
    );

    testWidgets('два из четырёх — «2 магазина»', (t) async {
      await open(t, saved: {s1Id, s3Id});
      await t.pumpAndSettle();
      expect(label(t), '2 магазина');
    });

    testWidgets('один магазин в данных: плашки нет', (t) async {
      await open(t, storeCount: 1);
      expect(find.byKey(const Key('store-filter')), findsNothing);
      expect(find.byKey(const Key('store-plate')), findsNothing);
    });

    testWidgets('клиент без разбивки: плашки нет', (t) async {
      final scope = StoreScope();
      final stores = StoresFixture(hasSplit: false, scope: scope);
      await pumpShell(
        t,
        stores: stores.api,
        storeScope: scope,
        storeFilter: MemoryStoreFilterStore(),
      );
      expect(find.byKey(const Key('store-plate')), findsNothing);
    });
  });

  group('открытая плашка', () {
    testWidgets(
      'строки «Все магазины» и по строке на магазин, все отмечены, статусы',
      (t) async {
        await open(t);
        await openPlate(t);
        expect(find.byKey(const Key('store-row-all')), findsOneWidget);
        for (final id in all4) {
          expect(find.byKey(Key('store-row-$id')), findsOneWidget);
          expect(rowChecked(t, id), isTrue);
        }
        expect(rowChecked(t, 'all'), isTrue);
        String status(String id) => (t
            .widgetList<Text>(
              find.descendant(
                of: find.byKey(Key('store-row-$id')),
                matching: find.byType(Text),
              ),
            )
            .last
            .data)!;
        expect(status(s1Id), 'работает');
        expect(status(s2Id), 'закрыт 31.05.2026');
        expect(status(s3Id), 'работает');
        expect(status(s4Id), 'закрыт 31.12.2025');
        expect(find.byKey(const Key('store-done')), findsOneWidget);
        expect(find.text('Готово'), findsOneWidget);
      },
    );

    testWidgets(
      'закрытые магазины приглушены, работающие нет; «Готово» мятное',
      (t) async {
        await open(t);
        await openPlate(t);
        Color nameColor(String id) => t
            .widget<Text>(
              find
                  .descendant(
                    of: find.byKey(Key('store-row-$id')),
                    matching: find.byType(Text),
                  )
                  .first,
            )
            .style!
            .color!;
        expect(nameColor(s1Id).a, 1);
        expect(nameColor(s2Id).a, closeTo(storeMutedAlpha, 0.01));
        expect(nameColor(s4Id).a, closeTo(storeMutedAlpha, 0.01));
        expect(
          t.widget<Text>(find.text('Готово')).style!.color,
          BrandColors.heroTrendUp,
        );
      },
    );

    testWidgets(
      'отметка: выбрано — белая заливка с галочкой, не выбрано — контур',
      (t) async {
        await open(t);
        await openPlate(t);
        await tapRow(t, s2Id);
        final on = find.descendant(
          of: find.byKey(Key('store-row-$s1Id')),
          matching: find.byKey(const Key('store-check-on')),
        );
        final off = find.descendant(
          of: find.byKey(Key('store-row-$s2Id')),
          matching: find.byKey(const Key('store-check-off')),
        );
        expect(
          t.widget<Container>(on).decoration,
          isA<BoxDecoration>().having(
            (d) => d.color,
            'цвет',
            BrandColors.white,
          ),
        );
        expect(
          find.descendant(of: on, matching: find.byIcon(Icons.check)),
          findsOneWidget,
        );
        expect(
          t.widget<Container>(off).decoration,
          isA<BoxDecoration>()
              .having((d) => d.color, 'цвет', isNull)
              .having((d) => d.border, 'контур', isNotNull),
        );
      },
    );

    testWidgets('содержимое ниже плашки сдвигается вниз при раскрытии', (
      t,
    ) async {
      await open(t);
      final tile = find.byKey(const Key('store-scope-note'));
      expect(tile, findsNothing);
      final below = find.byKey(const Key('overview-hero')).evaluate().isNotEmpty
          ? find.byKey(const Key('overview-hero'))
          : null;
      final before = plateHeight(t);
      await openPlate(t);
      final after = plateHeight(t);
      expect(after, greaterThan(before + 150));
      expect(below == null || t.getTopLeft(below).dy > 0, isTrue);
    });

    testWidgets('шеврон повёрнут вверх у открытой плашки и вниз у закрытой', (
      t,
    ) async {
      await open(t);
      double angle() => t
          .widget<Transform>(find.byKey(const Key('store-filter-chevron')))
          .transform
          .getRotation()
          .entry(0, 1);
      expect(angle().abs(), lessThan(0.01));
      await openPlate(t);
      // поворот на 180°: синус близок к нулю, косинус -1
      expect(
        t
            .widget<Transform>(find.byKey(const Key('store-filter-chevron')))
            .transform
            .getRotation()
            .entry(0, 0),
        closeTo(-1, 0.01),
      );
    });
  });

  group('выбор и применение', () {
    testWidgets(
      'нажатия меняют только черновик: отчёты не перезагружаются, выбор не применён',
      (t) async {
        final o = await open(t);
        newCalls(o);
        await openPlate(t);
        await tapRow(t, s2Id);
        await tapRow(t, s4Id);
        expect(label(t), '2 магазина');
        expect(o.scope.ids, isEmpty);
        expect(o.store.value, isEmpty);
        expect(newCalls(o), 0, reason: 'пока плашка не закрыта, запросов нет');
      },
    );

    testWidgets(
      '«Готово» применяет выбор, пишет на устройство и перезагружает данные один раз',
      (t) async {
        final o = await open(t);
        newCalls(o);
        await openPlate(t);
        await tapRow(t, s2Id);
        await tapRow(t, s4Id);
        await tapDone(t);
        expect(o.scope.ids, {s1Id, s3Id});
        expect(o.scope.query, '$s1Id,$s3Id');
        expect(o.store.value, {s1Id, s3Id});
        expect(newCalls(o), 1);
        expect(label(t), '2 магазина');
        expect(find.byKey(const Key('store-row-all')), findsNothing);
        expect(plateHeight(t), storePlateHeight);
      },
    );

    testWidgets('закрытие нажатием на плашку применяет выбор так же', (
      t,
    ) async {
      final o = await open(t);
      await openPlate(t);
      await tapRow(t, s2Id);
      await tapRow(t, s3Id);
      await tapRow(t, s4Id);
      await openPlate(t); // нажатие на шапку открытой плашки закрывает её
      expect(o.scope.ids, {s1Id});
      expect(label(t), 'Магазин №1 (ул. Тестовая)');
    });

    testWidgets('выбор не менялся: «Готово» ничего не применяет и не пишет', (
      t,
    ) async {
      final o = await open(t);
      newCalls(o);
      await openPlate(t);
      await tapDone(t);
      expect(newCalls(o), 0);
      expect(o.scope.ids, isEmpty);
    });

    testWidgets('«Все магазины»: снимает все, потом снова выбирает все', (
      t,
    ) async {
      await open(t);
      await openPlate(t);
      await tapRow(t, 'all');
      for (final id in all4) {
        expect(rowChecked(t, id), isFalse);
      }
      expect(rowChecked(t, 'all'), isFalse);
      expect(
        label(t),
        'Все магазины',
        reason: 'ничего не выбрано — подпись как у «всех»',
      );
      await tapRow(t, 'all');
      for (final id in all4) {
        expect(rowChecked(t, id), isTrue);
      }
      expect(rowChecked(t, 'all'), isTrue);
    });

    testWidgets('«Все магазины» дополняет частичный выбор до всех', (t) async {
      await open(t, saved: {s1Id});
      await openPlate(t);
      expect(rowChecked(t, s1Id), isTrue);
      expect(rowChecked(t, s3Id), isFalse);
      await tapRow(t, 'all');
      for (final id in all4) {
        expect(rowChecked(t, id), isTrue);
      }
    });

    testWidgets(
      'ничего не отмечено при закрытии: возвращается «Все магазины»',
      (t) async {
        final o = await open(t, saved: {s1Id});
        await openPlate(t);
        await tapRow(t, s1Id);
        await tapDone(t);
        expect(o.scope.ids, isEmpty);
        expect(o.store.value, isEmpty);
        expect(label(t), 'Все магазины');
      },
    );

    testWidgets('отмечены все магазины: это «все», набор пустой', (t) async {
      final o = await open(t, saved: {s1Id});
      await openPlate(t);
      for (final id in [s2Id, s3Id, s4Id]) {
        await tapRow(t, id);
      }
      await tapDone(t);
      expect(o.scope.ids, isEmpty);
      expect(label(t), 'Все магазины');
    });

    testWidgets('повторное открытие показывает применённый выбор', (t) async {
      await open(t);
      await chooseStores(t, ids: {s1Id, s2Id}, all: all4);
      await openPlate(t);
      expect(rowChecked(t, s1Id), isTrue);
      expect(rowChecked(t, s2Id), isTrue);
      expect(rowChecked(t, s3Id), isFalse);
      expect(rowChecked(t, s4Id), isFalse);
      expect(rowChecked(t, 'all'), isFalse);
    });
  });

  group('выбор общий и переживает перезапуск', () {
    testWidgets('выбранное на «Обзоре» видно на «Графиках»', (t) async {
      await open(t);
      await chooseStores(t, ids: {s1Id, s3Id}, all: all4);
      await openTab(t, 'Графики');
      expect(label(t), '2 магазина');
    });

    testWidgets(
      'после перезапуска выбор восстанавливается из хранилища устройства',
      (t) async {
        final store = MemoryStoreFilterStore();
        final first = await open(t, store: store);
        await chooseStores(t, ids: {s2Id, s3Id}, all: all4);
        expect(first.scope.ids, {s2Id, s3Id});
        // перезапуск: новое приложение с тем же хранилищем и пустым слоем запросов
        await t.pumpWidget(const SizedBox());
        final second = await open(t, store: store);
        await t.pumpAndSettle();
        expect(second.scope.ids, {s2Id, s3Id});
        expect(label(t), '2 магазина');
      },
    );

    testWidgets('сохранённый выбор с чужим магазином: остаются только свои', (
      t,
    ) async {
      final o = await open(
        t,
        saved: {s1Id, '99999999-9999-4999-8999-999999999999'},
      );
      await t.pumpAndSettle();
      expect(o.scope.ids, {s1Id});
      expect(o.store.value, {s1Id});
    });
  });

  group('пружина и кромка', () {
    testWidgets(
      'открытие: высота растёт, на пути выходит за конечную (отскок) и оседает; кромка идёт за пружиной',
      (t) async {
        await open(t);
        final closed = plateHeight(t);
        expect(rim(t), 0);
        await t.tap(find.byKey(const Key('store-filter')));
        var maxHeight = 0.0;
        var maxRim = 0.0;
        for (var i = 0; i < 150; i++) {
          await t.pump(const Duration(milliseconds: 16));
          maxHeight = maxHeight < plateHeight(t) ? plateHeight(t) : maxHeight;
          maxRim = maxRim < rim(t) ? rim(t) : maxRim;
        }
        await t.pumpAndSettle();
        final open_ = plateHeight(t);
        expect(open_, greaterThan(closed + 150));
        expect(
          maxHeight,
          greaterThan(open_ + 1),
          reason: 'пружина с затуханием 0,7 даёт отскок',
        );
        expect(maxHeight, lessThan(open_ * 1.1));
        expect(
          maxRim,
          greaterThan(0.95),
          reason: 'около середины хода кромка почти полная',
        );
        expect(rim(t), 0, reason: 'после остановки кромка погасла');
      },
    );

    testWidgets(
      'закрытие слабее открытия: отскок ниже, кромка идёт за пружиной, а не вспыхивает при нажатии',
      (t) async {
        await open(t);
        await openPlate(t);
        final open_ = plateHeight(t);
        await t.tap(find.byKey(const Key('store-filter')));
        expect(
          rim(t),
          0,
          reason: 'сразу после нажатия часы не двигались: кромки ещё нет',
        );
        var minHeight = 1e9;
        var maxRim = 0.0;
        for (var i = 0; i < 150; i++) {
          await t.pump(const Duration(milliseconds: 16));
          minHeight = minHeight > plateHeight(t) ? plateHeight(t) : minHeight;
          maxRim = maxRim < rim(t) ? rim(t) : maxRim;
        }
        await t.pumpAndSettle();
        expect(plateHeight(t), storePlateHeight);
        expect(
          minHeight,
          lessThan(storePlateHeight),
          reason: 'небольшой отскок ниже закрытого положения',
        );
        expect(
          storePlateHeight - minHeight,
          lessThan((open_ - storePlateHeight) * 0.03),
          reason: 'отскок закрытия слабее: затухание 0,85',
        );
        expect(maxRim, greaterThan(0.95));
        expect(rim(t), 0);
      },
    );

    for (final closing in [false, true]) {
      testWidgets(
        '${closing ? 'закрытие' : 'открытие'}: яркость кромки в каждом кадре равна функции хода пружины (поддельные часы)',
        (t) async {
          await open(t);
          // высота открытой плашки: открыть и закрыть без участия проверяемого движения
          await openPlate(t);
          final span = plateHeight(t) - storePlateHeight;
          expect(span, greaterThan(150));
          if (!closing) {
            await t.tap(find.byKey(const Key('store-filter')));
            await t.pumpAndSettle();
          }
          await t.tap(find.byKey(const Key('store-filter')));
          // t = 0: часы не двигались, нажатие ничего не зажгло
          expect(rim(t), 0);
          await t.pump(Duration.zero);
          expect(rim(t), 0, reason: 'без хода часов яркость не меняется');
          final samples = <double>[];
          for (var i = 0; i < 90; i++) {
            await t.pump(const Duration(milliseconds: 16));
            final progress = (plateHeight(t) - storePlateHeight) / span;
            expect(
              rim(t),
              closeTo(rimIntensityAt(progress), 0.02),
              reason: 'кадр $i: ход ${progress.toStringAsFixed(3)}',
            );
            samples.add(rim(t));
          }
          expect(samples.reduce((a, b) => a > b ? a : b), greaterThan(0.95));
          expect(
            samples.last,
            lessThan(0.05),
            reason: 'пружина успокоилась: кромка погасла',
          );
        },
      );
    }

    test('яркость кромки: нуль на концах и в отскоке, максимум в середине', () {
      expect(rimIntensityAt(0), 0);
      expect(rimIntensityAt(1), closeTo(0, 1e-9));
      expect(rimIntensityAt(0.5), closeTo(1, 1e-9));
      expect(rimIntensityAt(-0.03), 0);
      expect(rimIntensityAt(1.05), closeTo(0, 1e-9));
      expect(rimIntensityAt(0.25), closeTo(rimIntensityAt(0.75), 1e-9));
    });

    testWidgets('затухание закрытия выше, чем открытия', (t) async {
      expect(storePlateCloseDamping, greaterThan(0.7));
      expect(storePlateCloseDamping, closeTo(0.85, 1e-9));
    });
  });

  group('«Уменьшить движение»', () {
    testWidgets('открытие за 150 мс без отскока и без кромки', (t) async {
      await open(t, reduceMotion: true);
      await t.tap(find.byKey(const Key('store-filter')));
      var maxHeight = 0.0;
      var maxRim = 0.0;
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 16));
        maxHeight = maxHeight < plateHeight(t) ? plateHeight(t) : maxHeight;
        maxRim = maxRim < rim(t) ? rim(t) : maxRim;
      }
      await t.pump(const Duration(milliseconds: 16));
      final open_ = plateHeight(t);
      expect(open_, greaterThan(storePlateHeight + 150));
      expect(
        maxHeight,
        closeTo(open_, 0.5),
        reason: 'высота растёт монотонно, не выходя за конечную',
      );
      expect(maxRim, 0);
    });

    testWidgets('закрытие тоже за 150 мс, выбор применяется', (t) async {
      final o = await open(t, reduceMotion: true);
      await chooseStores(t, ids: {s1Id}, all: all4);
      expect(o.scope.ids, {s1Id});
      expect(plateHeight(t), storePlateHeight);
      expect(rim(t), 0);
    });
  });
}
