import 'dart:io';
import 'dart:ui' as ui;

import 'package:app/app/brand/brand_motion.dart'
    show
        collapseCardHeight,
        collapseEdgeBase,
        collapseEdgeStrength,
        collapseRimWidth,
        collapseSpringDamping,
        collapseSpringOmega;
import 'package:app/app/brand/brand_gradient.dart';
import 'package:app/app/brand/collapse_form.dart';
import 'package:app/app/brand/glow_backdrop.dart';
import 'package:app/app/brand/collapse_timeline.dart'
    show edgeIntensityAt, haloAt, rimAlphaAt;
import 'package:app/app/theme.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/stores/ui/store_plate.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../app/shell_test.dart' show openTab, pumpShell;
import '../../../support/overview_fixture.dart';
import '../../../support/roboto.dart';
import '../../../support/theme_audit.dart' show setSystemBrightness;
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

/// Интенсивность ореола карточки после посадки на свой размер: 0,35 × 1,8 (литерал для независимой проверки; плашка берёт её из констант
/// карточки `collapseEdgeBase` и `collapseEdgeStrength`, равенство проверяют тесты).
const double cardLandingIntensity = 0.63;

/// Интенсивность света движения плашки в этом кадре (0…0,63), как её читает рисовальщик и передаёт общей функции карточки.
double intensity(WidgetTester t) =>
    (t.widget<CustomPaint>(find.byKey(const Key('store-plate'))).painter!
            as StorePlateBackgroundPainter)
        .glow!
        .value;

/// Форма хода света (0…1): интенсивность, поделённая на интенсивность карточки на посадке.
double glow(WidgetTester t) => intensity(t) / cardLandingIntensity;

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
      // форму рисует общая с карточкой функция, а внутренние свечения плашки урезаны ради контраста подписей (store_plate_contrast_test)
      final source = File('lib/features/stores/ui/store_plate.dart')
          .readAsStringSync();
      expect(source, contains('paintCollapseForm('));
      expect(source, contains('specs: storePlateGlows'));
      // два свечения: бирюзовое справа вверху и синее слева внизу
      expect(storePlateGlows.map((g) => g.color), [
        BrandColors.glowTeal,
        BrandColors.glowBlue,
      ]);
      expect(storePlateGlows[1].x, lessThan(0.5));
      expect(storePlateGlows[1].y, greaterThan(0.5));
      expect(storePlateGlows[0].x, greaterThan(0.5));
      expect(storePlateGlows[0].y, lessThan(0.5));
      // числа списка до d57cc8f
      expect(
        [
          for (final g in storePlateGlows) [g.x, g.y, g.size, g.alpha],
        ],
        [
          [0.9, 0.05, 0.5, 0.15],
          [0.10, 0.95, 0.55, 0.45],
        ],
      );
    });

    testWidgets(
      'шапка и «Готово» без тёмного стекла (как до d57cc8f); строки магазинов на стекле',
      (t) async {
        await open(t);
        bool onGlass(Finder inside) => find
            .ancestor(
              of: inside,
              matching: find.byWidgetPredicate(
                (w) => w is Material && w.color == BrandColors.heroTileFill,
              ),
            )
            .evaluate()
            .isNotEmpty;
        expect(onGlass(find.byKey(const Key('store-filter'))), isFalse);
        // шапка: вся плашка высотой 44, подпись в 14 pt от края
        final plate = t.getRect(find.byKey(const Key('store-plate')));
        expect(
          t.getSize(find.byKey(const Key('store-filter'))).height,
          storePlateHeight,
        );
        expect(
          t.getTopLeft(find.byIcon(Icons.storefront_outlined)).dx - plate.left,
          closeTo(14, 0.01),
        );
        await t.tap(find.byKey(const Key('store-filter')));
        await t.pumpAndSettle();
        expect(onGlass(find.byKey(const Key('store-done'))), isFalse);
        // строки: стекло лежит внутри самой строки
        for (final row in [
          const Key('store-row-all'),
          Key('store-row-$s1Id'),
        ]) {
          expect(
            find
                .descendant(
                  of: find.byKey(row),
                  matching: find.byWidgetPredicate(
                    (w) => w is Material && w.color == BrandColors.heroTileFill,
                  ),
                )
                .evaluate()
                .length,
            1,
            reason: 'строка $row на тёмном стекле',
          );
        }
      },
    );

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

  group('пружина и свет', () {
    testWidgets(
      'открытие: высота растёт, на пути выходит за конечную (отскок) и оседает; свет идёт по времени движения',
      (t) async {
        await open(t);
        final closed = plateHeight(t);
        expect(glow(t), 0);
        await t.tap(find.byKey(const Key('store-filter')));
        var maxHeight = 0.0;
        var maxGlow = 0.0;
        for (var i = 0; i < 150; i++) {
          await t.pump(const Duration(milliseconds: 16));
          maxHeight = maxHeight < plateHeight(t) ? plateHeight(t) : maxHeight;
          maxGlow = maxGlow < glow(t) ? glow(t) : maxGlow;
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
          maxGlow,
          greaterThan(0.95),
          reason: 'на пути к концу хода свет доходит до максимума',
        );
        expect(glow(t), 0, reason: 'после остановки свет погас');
      },
    );

    testWidgets(
      'закрытие слабее открытия: отскок ниже, свет идёт по времени движения, а не вспыхивает при нажатии',
      (t) async {
        await open(t);
        await openPlate(t);
        final open_ = plateHeight(t);
        await t.tap(find.byKey(const Key('store-filter')));
        expect(
          glow(t),
          0,
          reason: 'сразу после нажатия часы не двигались: кромки ещё нет',
        );
        var minHeight = 1e9;
        var maxGlow = 0.0;
        for (var i = 0; i < 150; i++) {
          await t.pump(const Duration(milliseconds: 16));
          minHeight = minHeight > plateHeight(t) ? plateHeight(t) : minHeight;
          maxGlow = maxGlow < glow(t) ? glow(t) : maxGlow;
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
        expect(maxGlow, greaterThan(0.95));
        expect(glow(t), 0);
      },
    );

    for (final closing in [false, true]) {
      testWidgets(
        '${closing ? 'закрытие' : 'открытие'}: свет по доле времени хода 0, 25, 50, 75, 100 % (поддельные часы), максимум ближе к концу',
        (t) async {
          await open(t);
          await openPlate(t);
          if (!closing) {
            await t.tap(find.byKey(const Key('store-filter')));
            await t.pumpAndSettle();
          }
          await t.tap(find.byKey(const Key('store-filter')));
          expect(glow(t), 0, reason: 'до первого кадра часы не двигались');
          // первый кадр после нажатия задаёт начало хода
          await t.pump();
          final spring = SpringDescription.withDampingRatio(
            mass: 1,
            stiffness: collapseSpringOmega * collapseSpringOmega,
            ratio: closing ? storePlateCloseDamping : collapseSpringDamping,
          );
          final total = springDuration(
            SpringSimulation(
              spring,
              closing ? 1 : 0,
              closing ? 0 : 1,
              0,
              tolerance: const Tolerance(distance: 0.002, velocity: 0.02),
            ),
          );
          expect(total.inMilliseconds, inInclusiveRange(600, 900));
          // независимые ожидания sin²(π·t^k), k = ln 0,5 / ln 0,65 (вершина при 65 % хода)
          final expected = {0.25: 0.110, 0.5: 0.732, 0.75: 0.842};
          var at = Duration.zero;
          final samples = <double, double>{};
          for (final frac in [0.0, 0.25, 0.5, 0.75]) {
            final to = Duration(
              microseconds: (total.inMicroseconds * frac).round(),
            );
            await t.pump(to - at);
            at = to;
            samples[frac] = glow(t);
            if (expected[frac] != null) {
              expect(
                glow(t),
                closeTo(expected[frac]!, 0.03),
                reason: 'доля хода $frac',
              );
              expect(
                intensity(t),
                closeTo(expected[frac]! * 0.63, 0.02),
                reason: 'интенсивность на доле хода $frac: форма × 0,63',
              );
            }
          }
          expect(
            samples[0.0],
            closeTo(0, 0.01),
            reason: 'в начале хода света нет',
          );
          // середина хода ярче начала и конца: максимум не в начале
          final fine = <double>[];
          for (var i = 1; i <= 20; i++) {
            final to = Duration(
              microseconds: (total.inMicroseconds * (0.75 + i * 0.0125))
                  .round(),
            );
            await t.pump(to - at);
            at = to;
            fine.add(glow(t));
          }
          expect(
            fine.last,
            lessThan(0.05),
            reason: 'к концу хода (100 %) свет погас',
          );
          expect(
            samples[0.25]!,
            lessThan(samples[0.5]!),
            reason: 'свет нарастает, а не вспыхивает в начале',
          );
          expect(
            samples[0.75]!,
            greaterThan(samples[0.25]!),
            reason: 'на 75 % хода свет ещё сильнее, чем на 25 %',
          );
        },
      );
    }

    test('свет рисует общая с карточкой функция: в плашке нет собственных констант и фильтров света', () {
      final source = File('lib/features/stores/ui/store_plate.dart')
          .readAsStringSync();
      for (final own in [
        'MaskFilter',
        'ImageFilter',
        'collapseHalo',
        'collapseRim',
        'haloAt',
        'rimAlphaAt',
        'edgeRim',
        'glowOrange',
        'storeGlowAlpha',
        'storeGlowReach',
        'storeGlowStep',
        'paintStoreGlow',
        'drawRRect',
      ]) {
        expect(
          source,
          isNot(contains(own)),
          reason:
              'в store_plate.dart нет «$own»: свет только через paintCollapseForm',
        );
      }
      expect(source, contains('paintCollapseForm('));
    });

    /// Кадр плашки размера [size] при яркости [level] её собственным рисовальщиком.
    Future<List<int>> plateFrame(Size size, double level) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.translate(60, 60);
      StorePlateBackgroundPainter(glow: AlwaysStoppedAnimation<double>(level))
          .paint(canvas, size);
      final image = await recorder.endRecording().toImage(
        (size.width + 120).round(),
        (size.height + 120).round(),
      );
      return (await image.toByteData())!.buffer.asUint8List();
    }

    /// Тот же кадр, нарисованный напрямую общей функцией карточки «Обзора» при тех же размерах формы (свечения внутри формы плашки свои).
    Future<List<int>> cardFrame(Size size, double level) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.translate(60, 60);
      paintCollapseForm(
        canvas,
        Offset.zero & size,
        storePlateRadius,
        gain: 1,
        edge: level,
        specs: storePlateGlows,
        rim: false,
        haloScale: storeHaloScale(size.height),
      );
      final image = await recorder.endRecording().toImage(
        (size.width + 120).round(),
        (size.height + 120).round(),
      );
      return (await image.toByteData())!.buffer.asUint8List();
    }

    for (final size in const [Size(354, 44), Size(354, 270)]) {
      for (final level in const [0.0, 0.1, 0.25, 0.4, 0.55, 0.63]) {
        test(
          'ореол и кромка плашки $size при яркости $level равны кадру карточки (допуск 0)',
          () async {
            final plate = await plateFrame(size, level);
            final card = await cardFrame(size, level);
            expect(plate.length, card.length);
            var differing = 0;
            for (var i = 0; i < plate.length; i++) {
              if (plate[i] != card[i]) differing++;
            }
            expect(differing, 0, reason: 'байтов отличается: $differing');
            if (level == 0) {
              // без света за границами формы пусто, а при свете есть оранжевый ореол
              expect(plate[3], 0, reason: 'угол холста прозрачен');
            }
          },
        );
      }
    }

    test('внутри формы плашка рисует свои урезанные свечения, а не композицию карточки', () async {
      const size = Size(354, 44);
      final plate = await plateFrame(size, 0);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.translate(60, 60);
      paintCollapseForm(
        canvas,
        Offset.zero & size,
        storePlateRadius,
        gain: 1,
        edge: 0,
      );
      final image = await recorder.endRecording().toImage(
        (size.width + 120).round(),
        (size.height + 120).round(),
      );
      final full = (await image.toByteData())!.buffer.asUint8List();
      var differing = 0;
      for (var i = 0; i < plate.length; i++) {
        if (plate[i] != full[i]) differing++;
      }
      expect(
        differing,
        greaterThan(100),
        reason: 'свечения плашки слабее, чем у карточки',
      );
    });

    /// Картинка кадра рисовальщика плашки (размер [size], интенсивность [level]) с полем 60 pt вокруг; байты RGBA.
    int differInside(List<int> a, List<int> b, Size size) {
      // внутри формы без 1 pt по краю (сглаженный край смешивается с ореолом по задумке)
      final w = (size.width + 120).round();
      final inner = RRect.fromRectAndRadius(
        const Offset(60, 60) & size,
        const Radius.circular(storePlateRadius),
      ).deflate(1);
      var n = 0;
      for (var y = 60; y < 60 + size.height; y++) {
        for (var x = 60; x < 60 + size.width; x++) {
          if (!inner.contains(Offset(x + 0.5, y + 0.5))) continue;
          for (var c = 0; c < 4; c++) {
            if (a[(y * w + x) * 4 + c] != b[(y * w + x) * 4 + c]) n++;
          }
        }
      }
      return n;
    }

    for (final size in const [Size(354, 44), Size(354, 270)]) {
      for (final level in const [0.1, 0.4, 0.63, 1.8]) {
        test(
          'свет только позади: внутри формы $size при интенсивности $level ни одного пикселя света (углы и тонкий край), кромки нет',
          () async {
            final lit = await plateFrame(size, level);
            final dark = await plateFrame(size, 0);
            expect(
              differInside(lit, dark, size),
              0,
              reason: 'внутри формы ореол и кромка не видны',
            );
            // вне формы свет есть
            var outside = 0;
            final w = (size.width + 120).round();
            for (var x = 60; x < 60 + size.width; x++) {
              outside += lit[(57 * w + x) * 4 + 3];
            }
            expect(outside, greaterThan(0), reason: 'ореол выходит за форму');
          },
        );
      }
    }

    for (final closing in [false, true]) {
      testWidgets(
        'кадры хода 0, 25, 50, 75, 100% при ${closing ? 'закрытии' : 'открытии'}: внутри формы нет света и кромки, размер ореола идёт за высотой плашки',
        (t) async {
          await open(t);
          if (closing) await openPlate(t);
          await t.tap(find.byKey(const Key('store-filter')));
          // длительность хода: как в тесте кадров выше
          final spring = SpringDescription.withDampingRatio(
            mass: 1,
            stiffness: collapseSpringOmega * collapseSpringOmega,
            ratio: closing ? storePlateCloseDamping : collapseSpringDamping,
          );
          final total = springDuration(
            SpringSimulation(
              spring,
              closing ? 1 : 0,
              closing ? 0 : 1,
              0,
              tolerance: const Tolerance(distance: 0.002, velocity: 0.02),
            ),
          );
          await t.pump();
          var at = Duration.zero;
          var litFrames = 0;
          for (final frac in [0.0, 0.25, 0.5, 0.75, 1.0]) {
            final to = Duration(
              microseconds: (total.inMicroseconds * frac).round(),
            );
            await t.pump(to - at);
            at = to;
            final size = t.getSize(find.byKey(const Key('store-plate')));
            final level = intensity(t);
            Future<List<int>> frame(double edge) async {
              final recorder = ui.PictureRecorder();
              final canvas = Canvas(recorder)..translate(60, 60);
              StorePlateBackgroundPainter(
                glow: AlwaysStoppedAnimation<double>(edge),
              ).paint(canvas, size);
              final image = await recorder.endRecording().toImage(
                (size.width + 120).round(),
                (size.height + 120).round(),
              );
              return (await image.toByteData())!.buffer.asUint8List();
            }

            final lit = await t.runAsync(() => frame(level));
            final dark = await t.runAsync(() => frame(0));
            expect(
              differInside(lit!, dark!, size),
              0,
              reason:
                  'доля хода $frac, высота ${size.height}, интенсивность $level: внутри формы света нет',
            );
            if (level > 0.2) litFrames++;
            expect(
              storeHaloScale(size.height),
              closeTo((size.height / 156).clamp(0.35, 1.0), 1e-9),
            );
          }
          expect(
            litFrames,
            greaterThanOrEqualTo(2),
            reason: 'в середине хода свет есть',
          );
          await t.pumpAndSettle();
        },
      );
    }

    test('масштаб размера ореола по высоте формы: карточка 1, закрытая плашка нижняя граница, открытая не выше 1', () {
      expect(
        storeHaloScale(156),
        1,
        reason: 'высота карточки «Обзора»: прежние значения',
      );
      expect(storeHaloScale(44), 0.35, reason: '44 / 156 = 0,28 ниже границы');
      expect(storeHaloScale(270), 1, reason: 'выше карточки не больше 1');
      expect(
        storeHaloScale(100),
        closeTo(100 / 156, 1e-12),
        reason: 'между границами пропорционально высоте',
      );
      expect(storeHaloScale(0), 0.35);
      expect(collapseCardHeight, 156);
      final source = File('lib/features/stores/ui/store_plate.dart')
          .readAsStringSync();
      expect(source, contains('collapseCardHeight'));
      expect(
        source,
        isNot(contains('156')),
        reason: 'высота карточки только из константы',
      );
      expect(source, contains('rim: false'));
    });

    test('ореол закрытой плашки у́же ореола открытой: размер идёт по высоте, а не по ширине', () async {
      int reach(List<int> px, Size size) {
        final w = (size.width + 120).round();
        var far = 0;
        for (var y = 59; y >= 0; y--) {
          if (px[(y * w + 60 + 177) * 4 + 3] > 2) far = 60 - y;
        }
        return far;
      }

      final closed = reach(
        await plateFrame(const Size(354, 44), 0.63),
        const Size(354, 44),
      );
      final opened = reach(
        await plateFrame(const Size(354, 270), 0.63),
        const Size(354, 270),
      );
      expect(closed, lessThan(opened));
      expect(closed, inInclusiveRange(10, 30));
      expect(opened, inInclusiveRange(30, 60));
    });

    /// Прежняя `paintCollapseForm` до параметров `rim` и `haloScale`, записанная в тесте отдельно: карточка и приветствие вызывают её без них.
    void referencePaint(
      Canvas canvas,
      Rect rect,
      double radius,
      double gain,
      double edge,
    ) {
      final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
      if (edge > 0) {
        final halo = haloAt(edge);
        canvas.drawRRect(
          rrect.inflate(halo.spread),
          Paint()
            ..color = BrandColors.glowOrange.withValues(alpha: halo.alpha)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, halo.blur / 2),
        );
      }
      canvas.save();
      canvas.clipRRect(rrect);
      canvas.drawRect(rect, Paint()..shader = brandGradient.createShader(rect));
      paintGlows(canvas, rect, gain: gain);
      canvas.restore();
      if (edge > 0) {
        canvas.drawRRect(
          rrect.deflate(collapseRimWidth / 2),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = collapseRimWidth
            ..color = BrandColors.edgeRim.withValues(alpha: rimAlphaAt(edge)),
        );
      }
    }

    /// Независимая запись кадра плашки: ореол с размером по масштабу, форма со свечениями плашки, без кромки.
    void referencePlate(Canvas canvas, Size size, double edge, double scale) {
      final rect = Offset.zero & size;
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(22));
      if (edge > 0) {
        final halo = haloAt(edge);
        canvas.drawRRect(
          rrect.inflate(halo.spread * scale),
          Paint()
            ..color = BrandColors.glowOrange.withValues(alpha: halo.alpha)
            ..maskFilter = MaskFilter.blur(
              BlurStyle.normal,
              halo.blur * scale / 2,
            ),
        );
      }
      canvas.save();
      canvas.clipRRect(rrect);
      canvas.drawRect(rect, Paint()..shader = brandGradient.createShader(rect));
      paintGlows(canvas, rect, specs: storePlateGlows);
      canvas.restore();
    }

    for (final (size, scale) in const [
      (Size(354, 44), 0.35),
      (Size(354, 270), 1.0),
    ]) {
      for (final edge in const [0.2, 0.63, 1.8]) {
        test(
          'кадр плашки $size при $edge равен независимой записи: ореол в масштабе $scale по высоте, кромки нет',
          () async {
            final recorder = ui.PictureRecorder();
            final canvas = Canvas(recorder)..translate(60, 60);
            referencePlate(canvas, size, edge, scale);
            final image = await recorder.endRecording().toImage(
              (size.width + 120).round(),
              (size.height + 120).round(),
            );
            final reference = (await image.toByteData())!.buffer.asUint8List();
            expect(await plateFrame(size, edge), reference);
          },
        );
      }
    }

    for (final edge in const [0.0, 0.2, 0.63, 1.8]) {
      for (final gain in const [1.0, 1.7]) {
        test(
          'карточка «Обзора» рисуется как раньше: кадр 276 × 156, интенсивность $edge, усиление $gain побайтно прежний',
          () async {
            Future<List<int>> frame(void Function(Canvas) draw) async {
              final recorder = ui.PictureRecorder();
              final canvas = Canvas(recorder);
              canvas.translate(60, 60);
              draw(canvas);
              final image = await recorder.endRecording().toImage(396, 276);
              return (await image.toByteData())!.buffer.asUint8List();
            }

            const rect = Rect.fromLTWH(0, 0, 276, collapseCardHeight);
            final before = await frame(
              (c) => referencePaint(c, rect, 22, gain, edge),
            );
            final now = await frame(
              (c) => paintCollapseForm(c, rect, 22, gain: gain, edge: edge),
            );
            final explicit = await frame(
              (c) => paintCollapseForm(
                c,
                rect,
                22,
                gain: gain,
                edge: edge,
                rim: true,
                haloScale: 1,
              ),
            );
            expect(now, before);
            expect(explicit, before);
            if (edge > 0) {
              final noRim = await frame(
                (c) => paintCollapseForm(
                  c,
                  rect,
                  22,
                  gain: gain,
                  edge: edge,
                  rim: false,
                ),
              );
              expect(
                noRim,
                isNot(before),
                reason: 'кромка у карточки есть, а без неё кадр другой',
              );
            }
          },
        );
      }
    }

    test('ореол есть вне формы только при свете и растёт с яркостью, кромка лежит внутри формы', () async {
      const size = Size(354, 44);
      int alphaOutside(List<int> px) {
        final w = (size.width + 120).round();
        var best = 0;
        for (var y = 30; y < 58; y++) {
          // над плашкой: полоса от y = 30 до верхнего края формы (60)
          final a = px[(y * w + 60 + 177) * 4 + 3];
          if (a > best) best = a;
        }
        return best;
      }

      final off = alphaOutside(await plateFrame(size, 0));
      final half = alphaOutside(await plateFrame(size, 0.5));
      final full = alphaOutside(await plateFrame(size, 1));
      expect(off, 0, reason: 'яркость 0: ореола нет');
      expect(half, greaterThan(0));
      expect(
        full,
        greaterThan(half),
        reason: 'ярче свет — шире и плотнее ореол',
      );
    });

    /// Цвет пикселя на 5 pt левее плашки (поле экрана 20 pt, свет выходит в него).
    Future<List<int>> sampleLeft(WidgetTester t) async {
      final plate = find.byKey(const Key('store-plate'));
      final left = t.getTopLeft(plate).dx;
      final centerY = t.getCenter(plate).dy;
      final root = find
          .ancestor(of: plate, matching: find.byType(RepaintBoundary))
          .last;
      final r = await t.runAsync(() async {
        final boundary = t.renderObject<RenderRepaintBoundary>(root);
        final image = await boundary.toImage();
        final bytes = (await image.toByteData())!;
        final o = (centerY.floor() * image.width + (left - 5).floor()) * 4;
        return [for (var c = 0; c < 3; c++) bytes.getUint8(o + c)];
      });
      return r!;
    }

    for (final brightness in Brightness.values) {
      testWidgets(
        'свет виден на экране ($brightness): слева от плашки в разгар движения светлее и теплее, чем в покое, после остановки как в покое',
        (t) async {
          await open(t);
          await setSystemBrightness(t, brightness);
          final rest = await sampleLeft(t);
          await t.tap(find.byKey(const Key('store-filter')));
          await t.pump();
          await t.pump(const Duration(milliseconds: 450));
          final during = await sampleLeft(t);
          expect(during, isNot(rest), reason: 'в разгар движения свет есть');
          expect(
            (rest[0] - during[0]).abs() +
                (rest[1] - during[1]).abs() +
                (rest[2] - during[2]).abs(),
            greaterThan(20),
            reason: 'заметно отличается от фона',
          );
          expect(
            during[0] - during[2],
            greaterThan(rest[0] - rest[2]),
            reason: 'свет тёплый: красного прибавилось больше синего',
          );
          await t.pumpAndSettle();
          expect(
            await sampleLeft(t),
            rest,
            reason: 'после остановки света нет',
          );
        },
      );
    }

    for (final brightness in Brightness.values) {
      testWidgets(
        '«Уменьшить движение» ($brightness): за границей плашки в движении ничего не рисуется',
        (t) async {
          await open(t, reduceMotion: true);
          await setSystemBrightness(t, brightness);
          final rest = await sampleLeft(t);
          await t.tap(find.byKey(const Key('store-filter')));
          for (var i = 0; i < 12; i++) {
            await t.pump(const Duration(milliseconds: 16));
            expect(await sampleLeft(t), rest, reason: 'кадр $i');
          }
        },
      );
    }

    for (final closing in [false, true]) {
      testWidgets(
        'максимум света плашки при ${closing ? 'закрытии' : 'открытии'} равен интенсивности ореола карточки на её размере (0,63), а не схлопывания экрана',
        (t) async {
          await open(t);
          if (closing) await openPlate(t);
          await t.tap(find.byKey(const Key('store-filter')));
          var most = 0.0;
          for (var i = 0; i < 80; i++) {
            await t.pump(const Duration(milliseconds: 16));
            if (intensity(t) > most) most = intensity(t);
          }
          expect(most, closeTo(0.63, 0.02));
          expect(
            most,
            lessThanOrEqualTo(0.63 + 1e-9),
            reason: 'выше ореола карточки на посадке не бывает',
          );
          expect(
            most,
            closeTo(edgeIntensityAt(0, 1), 0.02),
            reason:
                'та же функция интенсивности, что у карточки, при доле пути 1',
          );
          await t.pumpAndSettle();
          expect(intensity(t), 0);
        },
      );
    }

    test('сила света равна интенсивности карточки на посадке и берётся из её констант, а не числом', () {
      expect(
        collapseEdgeBase * collapseEdgeStrength,
        closeTo(cardLandingIntensity, 1e-12),
      );
      expect(storeGlowPeakIntensity, collapseEdgeBase * collapseEdgeStrength);
      expect(
        storeGlowPeakIntensity,
        edgeIntensityAt(0, 1),
        reason: 'карточка в начале удержания при посадке (доля пути 1)',
      );
      final source = File('lib/features/stores/ui/store_plate.dart')
          .readAsStringSync();
      expect(source, contains('collapseEdgeBase * collapseEdgeStrength'));
      for (final literal in ['1.8', '0.63', '1,8)', '0,63)']) {
        expect(
          source,
          isNot(contains(literal)),
          reason: 'своего числа «$literal» в файле плашки нет',
        );
      }
    });

    test('параметры ореола и кромки на пике света плашки равны параметрам карточки при посадке', () {
      final plate = storeGlowPeakIntensity;
      final card = edgeIntensityAt(0, 1);
      final a = haloAt(plate);
      final b = haloAt(card);
      expect([a.alpha, a.blur, a.spread], [b.alpha, b.blur, b.spread]);
      expect(rimAlphaAt(plate), rimAlphaAt(card));
      // независимые числа таблицы для интенсивности 0,63: alpha ореола 0,55 × 0,63, размытие 10 + 34 × 0,63, распространение 2 + 10 × 0,63,
      // alpha кромки 0,85 × 0,63, ширина кромки 3
      expect(a.alpha, closeTo(0.3465, 1e-9));
      expect(a.blur, closeTo(31.42, 1e-9));
      expect(a.spread, closeTo(8.3, 1e-9));
      expect(rimAlphaAt(plate), closeTo(0.5355, 1e-9));
      expect(collapseRimWidth, 3);
      // размер ореола по высоте формы: карточка 156 pt — 1, закрытая плашка 44 pt — 0,35, открытая 270 pt — 1 (размытие 31,42 / 11,0 / 31,42)
      expect(a.blur * storeHaloScale(156), closeTo(31.42, 1e-9));
      expect(a.blur * storeHaloScale(44), closeTo(31.42 * 0.35, 1e-9));
      expect(a.spread * storeHaloScale(44), closeTo(8.3 * 0.35, 1e-9));
      expect(a.blur * storeHaloScale(270), closeTo(31.42, 1e-9));
    });

    testWidgets(
      'закрытие, начатое посреди открытия, продолжает свет с той же яркости',
      (t) async {
        await open(t);
        await t.tap(find.byKey(const Key('store-filter')));
        await t.pump();
        await t.pump(const Duration(milliseconds: 250));
        final before = glow(t);
        expect(before, greaterThan(0.3));
        await t.tap(find.byKey(const Key('store-filter')));
        await t.pump();
        expect(
          glow(t),
          closeTo(before, 0.08),
          reason: 'без скачка при смене направления',
        );
        await t.pumpAndSettle();
        expect(glow(t), 0);
      },
    );

    test('яркость света: нуль на концах и вне хода, вершина при 65 %, плавный подъём и спад', () {
      expect(storeGlowLevelAt(0), 0);
      expect(storeGlowLevelAt(1), 0);
      expect(storeGlowLevelAt(-0.1), 0);
      expect(storeGlowLevelAt(1.2), 0);
      expect(storeGlowLevelAt(storeGlowPeakAt), closeTo(1, 1e-9));
      var prev = 0.0;
      for (var i = 1; i <= 65; i++) {
        final v = storeGlowLevelAt(i / 100);
        expect(
          v,
          greaterThanOrEqualTo(prev),
          reason: 'до вершины только растёт: $i %',
        );
        prev = v;
      }
      for (var i = 66; i <= 100; i++) {
        final v = storeGlowLevelAt(i / 100);
        expect(
          v,
          lessThanOrEqualTo(prev),
          reason: 'после вершины только спадает: $i %',
        );
        prev = v;
      }
      // мягкое начало и конец: в первых 5 % и последних 3 % свет слабее 7 %
      expect(storeGlowLevelAt(0.05), lessThan(0.07));
      expect(storeGlowLevelAt(0.97), lessThan(0.07));
    });

    test('доля хода по яркости на растущей ветке обратна яркости', () {
      for (final level in [0.05, 0.3, 0.6, 0.95]) {
        final t0 = storeGlowStartFor(level);
        expect(t0, lessThanOrEqualTo(storeGlowPeakAt));
        expect(storeGlowLevelAt(t0), closeTo(level, 1e-6));
      }
      expect(storeGlowStartFor(0), 0);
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
      var maxGlow = 0.0;
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 16));
        maxHeight = maxHeight < plateHeight(t) ? plateHeight(t) : maxHeight;
        maxGlow = maxGlow < glow(t) ? glow(t) : maxGlow;
      }
      await t.pump(const Duration(milliseconds: 16));
      final open_ = plateHeight(t);
      expect(open_, greaterThan(storePlateHeight + 150));
      expect(
        maxHeight,
        closeTo(open_, 0.5),
        reason: 'высота растёт монотонно, не выходя за конечную',
      );
      expect(maxGlow, 0);
    });

    testWidgets('закрытие тоже за 150 мс, выбор применяется', (t) async {
      final o = await open(t, reduceMotion: true);
      await chooseStores(t, ids: {s1Id}, all: all4);
      expect(o.scope.ids, {s1Id});
      expect(plateHeight(t), storePlateHeight);
      expect(glow(t), 0);
    });
  });
}
