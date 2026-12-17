import 'dart:async';

import 'package:app/app/brand/brand_motion.dart';
import 'package:app/app/money_loader.dart' show moneyLoaderAnimationsEnabled;
import 'package:app/app/router.dart' show expensesPath, storesPath;
import 'package:app/core/network/api_error.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:app/features/stores/bloc/stores_cubits.dart';
import 'package:app/features/stores/data/store_scope.dart';
import 'package:app/features/stores/data/stores_models.dart';
import 'package:app/features/stores/ui/store_filter.dart';
import 'package:app/features/stores/ui/store_plate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../../../app/shell_test.dart' show nav, pumpShell;
import '../../../support/expenses_fixture.dart';
import '../../../support/overview_fixture.dart';
import '../../../support/roboto.dart';
import '../../../support/stores_fixture.dart';

// Плашка магазинов не моргает на первой загрузке: до справочников её и места под неё нет, потом она один раз проявляется и дальше ни в
// одном кадре не скрыта и не пересоздаётся (даты «Обзора», обновление справочников, ошибка обновления, смена вкладки и возврат).
// Четыре экрана с плашкой: «Обзор», «Графики», «Расходы», «Магазины».

class Gates {
  Completer<Dimensions> dims = Completer<Dimensions>();
  final insight = Completer<InsightCard>();
  final balanceDone = Completer<BalanceSummary>();
}

class Opened {
  Opened(this.gates, this.stores);

  final Gates gates;
  final StoresFixture stores;
}

Future<Opened> open(WidgetTester t) async {
  final before = moneyLoaderAnimationsEnabled;
  addTearDown(() => moneyLoaderAnimationsEnabled = before);
  final gates = Gates();
  final scope = StoreScope();
  final stores = StoresFixture(storeCount: 3, scope: scope);
  final overview = OverviewFixture();
  when(() => stores.api.dimensions()).thenAnswer((_) => gates.dims.future);
  when(overview.api.dailyInsight).thenAnswer((_) => gates.insight.future);
  when(overview.api.balance).thenAnswer((_) => gates.balanceDone.future);
  await pumpShell(
    t,
    overview: overview,
    expenses: ExpensesFixture(),
    stores: stores.api,
    storeScope: scope,
    storeFilter: MemoryStoreFilterStore(const {}),
  );
  // движение включается после первой раскладки: с бегущими заглушками загрузки pumpAndSettle не завершается
  moneyLoaderAnimationsEnabled = true;
  return Opened(gates, stores);
}

/// Нажатие по вкладке без `pumpAndSettle`: пока идут запросы, заглушки загрузки анимированы и экран не успокаивается.
Future<void> openTab(WidgetTester t, String label) async {
  await t.tap(nav(label));
  await t.pump();
  await t.pump(const Duration(milliseconds: 700));
}

Finder get plate => find.byKey(const Key('store-plate'));

Dimensions dimsOf({int count = 3}) =>
    Dimensions.fromJson(dimensionsJson(storeCount: count));

/// Ближайшее присутствие плашки (блок экрана) над плашкой [e] и прозрачность проявления между ними; переход маршрута и вкладок не считается.
({Element? block, double opacity}) _presence(Element e) {
  Element? block;
  var o = 1.0;
  e.visitAncestorElements((a) {
    final w = a.widget;
    if (w is StoreFilterBar || w is StoreScopeBlock) {
      block = a;
      return false;
    }
    if (w is FadeTransition) o *= w.opacity.value;
    return true;
  });
  return (block: block, opacity: o);
}

/// Элемент плашки самого нового экрана (последний найденный).
Element? get _plateElement {
  final all = plate.evaluate();
  return all.isEmpty ? null : all.last;
}

/// Прозрачность проявления плашки в этом кадре (1 — проявилась полностью); `null` — плашки на экране нет.
double? opacity(WidgetTester t) {
  final e = _plateElement;
  return e == null ? null : _presence(e).opacity;
}

/// Высота места под плашку вместе с отступами (блок экрана целиком): растёт плавно, а не скачком.
double slotHeight(WidgetTester t) {
  final e = _plateElement;
  final block = e == null ? null : _presence(e).block;
  return block == null ? 0 : (block.renderObject! as RenderBox).size.height;
}

/// Прокручивает кадры и в каждом проверяет, что плашка на месте, видна полностью, тем же состоянием и того же роста.
Future<void> expectStable(
  WidgetTester t,
  State first,
  double slot, {
  int frames = 30,
}) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 16));
    expect(opacity(t), 1.0, reason: 'кадр $i: плашка видна полностью');
    expect(
      identical(t.state(find.byType(StorePlate).last), first),
      isTrue,
      reason: 'кадр $i: плашка не пересоздана',
    );
    expect(slotHeight(t), slot, reason: 'кадр $i: место под плашку не прыгает');
  }
}

Future<State> appear(WidgetTester t, Opened o) async {
  expect(plate, findsNothing, reason: 'до ответа справочников плашки нет');
  o.gates.dims.complete(dimsOf());
  await t.pump();
  await t.pump();
  final opacities = <double>[opacity(t)!];
  final slots = <double>[slotHeight(t)];
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 16));
    opacities.add(opacity(t)!);
    slots.add(slotHeight(t));
  }
  expect(
    opacities.first,
    lessThan(0.2),
    reason: 'проявление начинается с нуля',
  );
  expect(opacities.last, 1.0);
  expect(
    slots.first,
    lessThan(slots.last / 2),
    reason: 'место растёт вместе с проявлением, а не появляется сразу',
  );
  for (var i = 1; i < opacities.length; i++) {
    expect(
      opacities[i],
      greaterThanOrEqualTo(opacities[i - 1]),
      reason: 'проявление только вперёд',
    );
    expect(
      slots[i],
      greaterThanOrEqualTo(slots[i - 1]),
      reason: 'место растёт, а не прыгает',
    );
  }
  await t.pump(contentFade);
  return t.state(find.byType(StorePlate).last);
}

void main() {
  setUpAll(loadRoboto);

  group('«Обзор»', () {
    testWidgets(
      'справочники, потом даты, обновление и ошибка обновления: плашка не моргает',
      (t) async {
        final o = await open(t);
        final first = await appear(t, o);
        final slot = slotHeight(t);

        // пришли даты свежести: список сдвигается, плашка остаётся тем же состоянием
        o.gates.insight.complete(card());
        o.gates.balanceDone.complete(balance());
        await expectStable(t, first, slot);

        // обновление справочников: данные остаются на время запроса
        final refresh = Completer<Dimensions>();
        when(() => o.stores.api.dimensions()).thenAnswer((_) => refresh.future);
        final cubit = t
            .element(find.byType(StorePlate))
            .read<DimensionsCubit>();
        unawaited(cubit.load());
        await expectStable(t, first, slot, frames: 5);

        // ошибка обновления: данные остаются, плашка тоже
        refresh.completeError(const ApiNetworkError());
        await expectStable(t, first, slot);

        // повторная загрузка с успехом: те же справочники, плашка тем же состоянием
        when(() => o.stores.api.dimensions()).thenAnswer((_) async => dimsOf());
        await cubit.load();
        await expectStable(t, first, slot);
      },
    );

    testWidgets(
      'даты пришли раньше справочников: плашка появляется один раз и остаётся',
      (t) async {
        final o = await open(t);
        o.gates.insight.complete(card());
        o.gates.balanceDone.complete(balance());
        await t.pump(const Duration(milliseconds: 50));
        final first = await appear(t, o);
        await expectStable(t, first, slotHeight(t));
      },
    );

    testWidgets(
      'смена вкладки и возврат: плашка на месте сразу, без нового проявления',
      (t) async {
        final o = await open(t);
        await appear(t, o);
        await openTab(t, 'Графики');
        await openTab(t, 'Обзор');
        expect(opacity(t), 1.0, reason: 'первый кадр после возврата');
      },
    );

    testWidgets(
      'справочники ответили «выбора нет»: плашки и места под неё нет',
      (t) async {
        final o = await open(t);
        o.gates.dims.complete(dimsOf(count: 1));
        await t.pump(const Duration(seconds: 1));
        expect(plate, findsNothing);
        expect(
          t.getSize(find.byType(StoreScopeBlock)).height,
          0,
          reason: 'места под плашку нет',
        );
      },
    );

    testWidgets(
      'сервер сказал, что выбора больше нет (один магазин): плашка уходит',
      (t) async {
        final o = await open(t);
        await appear(t, o);
        when(() => o.stores.api.dimensions())
            .thenAnswer((_) async => dimsOf(count: 1));
        await t.element(find.byType(StorePlate)).read<DimensionsCubit>().load();
        await t.pump();
        expect(plate, findsNothing);
        expect(slotHeight(t), 0);
      },
    );

    testWidgets(
      'экран открыт, когда справочники уже есть («назад», новый экран): плашка видна с первого кадра',
      (t) async {
        final o = await open(t);
        await appear(t, o);
        final context = t.element(find.byType(Scaffold).first);
        GoRouter.of(context).go(storesPath);
        await t.pump();
        for (var i = 0; i < 40; i++) {
          await t.pump(const Duration(milliseconds: 16));
          if (plate.evaluate().isNotEmpty) {
            expect(opacity(t), 1.0, reason: 'кадр $i: без нового проявления');
            expect(
              slotHeight(t),
              greaterThan(44),
              reason: 'кадр $i: место сразу полное',
            );
          }
        }
        expect(plate, findsOneWidget);
      },
    );

    testWidgets(
      'доступ закрыт посреди работы (сессия кончилась): показанная плашка не гаснет раньше экрана',
      (t) async {
        final o = await open(t);
        await appear(t, o);
        when(() => o.stores.api.dimensions())
            .thenAnswer((_) async => throw const ApiUnauthorized());
        await t.element(find.byType(StorePlate)).read<DimensionsCubit>().load();
        await t.pump();
        expect(opacity(t), 1.0);
      },
    );

    testWidgets(
      'плашка ушла (остался один магазин) и вернулась: проявляется заново',
      (t) async {
        final o = await open(t);
        await appear(t, o);
        final cubit = t
            .element(find.byType(StorePlate))
            .read<DimensionsCubit>();
        when(() => o.stores.api.dimensions())
            .thenAnswer((_) async => dimsOf(count: 1));
        await cubit.load();
        await t.pump();
        expect(plate, findsNothing);
        when(() => o.stores.api.dimensions()).thenAnswer((_) async => dimsOf());
        await cubit.load();
        await t.pump();
        await t.pump();
        expect(
          opacity(t),
          lessThan(0.2),
          reason: 'вернулась с нуля, а не сразу',
        );
        await t.pump(contentFade);
        expect(opacity(t), 1.0);
      },
    );

    testWidgets(
      'готовую плашку ничто не обрезает (свет движения выходит за её край), пока идёт проявление обрезка есть',
      (t) async {
        final o = await open(t);
        o.gates.dims.complete(dimsOf());
        await t.pump();
        await t.pump();
        await t.pump(const Duration(milliseconds: 40));
        List<Clip> clips() {
          final found = <Clip>[];
          _plateElement!.visitAncestorElements((a) {
            final w = a.widget;
            if (w is StoreFilterBar || w is StoreScopeBlock) return false;
            if (w is ClipRect) found.add(w.clipBehavior);
            return true;
          });
          return found;
        }

        expect(clips(), [Clip.hardEdge], reason: 'идёт проявление');
        await t.pump(contentFade);
        expect(clips(), [
          Clip.none,
        ], reason: 'проявилась: света ничто не режет');
      },
    );

    testWidgets('«Уменьшить движение»: плашка появляется сразу', (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final o = await open(t);
      o.gates.dims.complete(dimsOf());
      await t.pump();
      await t.pump();
      expect(opacity(t), 1.0);
    });
  });

  group('остальные экраны с плашкой', () {
    Future<void> goTo(WidgetTester t, String path) async {
      final context = t.element(find.byType(Scaffold).first);
      GoRouter.of(context).go(path);
      await t.pump();
      await t.pump(const Duration(milliseconds: 700));
    }

    testWidgets('«Графики»', (t) async {
      final o = await open(t);
      await openTab(t, 'Графики');
      final first = await appear(t, o);
      await expectStable(t, first, slotHeight(t));
    });

    testWidgets('«Расходы»', (t) async {
      final o = await open(t);
      await goTo(t, expensesPath);
      final first = await appear(t, o);
      await expectStable(t, first, slotHeight(t));
    });

    testWidgets('«Магазины»', (t) async {
      final o = await open(t);
      await goTo(t, storesPath);
      final first = await appear(t, o);
      await expectStable(t, first, slotHeight(t));
    });
  });
}
