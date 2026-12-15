import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/stores/data/stores_models.dart';
import 'package:app/features/stores/domain/store_selection.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/stores_fixture.dart';

// Правила выбора магазинов в плашке: чистая логика набора.

Dimensions dims(int n) => Dimensions.fromJson(dimensionsJson(storeCount: n));

void main() {
  final four = dims(4);
  final two = dims(2);

  group('приведение выбора', () {
    test('пустой набор и полный набор — «все магазины» (пустой)', () {
      expect(normalizeSelection(two, {}), isEmpty);
      expect(normalizeSelection(two, {s1Id, s2Id}), isEmpty);
      expect(normalizeSelection(four, {s1Id, s2Id, s3Id, s4Id}), isEmpty);
    });

    test('часть магазинов остаётся как есть', () {
      expect(normalizeSelection(four, {s1Id}), {s1Id});
      expect(normalizeSelection(four, {s1Id, s2Id, s3Id}), {s1Id, s2Id, s3Id});
    });

    test('чужие идентификаторы отбрасываются, а полный набор определяется по своим', () {
      expect(normalizeSelection(two, {s1Id, 'чужой'}), {s1Id});
      expect(normalizeSelection(two, {'чужой'}), isEmpty);
      expect(normalizeSelection(two, {s1Id, s2Id, 'чужой'}), isEmpty);
    });

    test('у клиента без магазинов любой набор — все', () {
      expect(normalizeSelection(dims(0), {s1Id}), isEmpty);
    });
  });

  group('черновик плашки', () {
    test('«все магазины» открываются с отмеченными всеми', () {
      expect(draftFrom(four, {}), {s1Id, s2Id, s3Id, s4Id});
    });

    test('частичный выбор открывается как есть и копией', () {
      final applied = {s1Id, s3Id};
      final draft = draftFrom(four, applied);
      expect(draft, {s1Id, s3Id});
      draft.add(s2Id);
      expect(applied, {s1Id, s3Id});
    });
  });

  group('нажатия', () {
    test(
      'магазин: отметка меняется на обратную, исходный набор не меняется',
      () {
        final start = {s1Id};
        expect(toggleStore(start, s2Id), {s1Id, s2Id});
        expect(toggleStore({s1Id, s2Id}, s2Id), {s1Id});
        expect(toggleStore({s1Id}, s1Id), isEmpty);
        expect(start, {s1Id});
      },
    );

    test('«Все магазины»: отмечены все — снимает всё, иначе отмечает все', () {
      expect(toggleAll(four, {s1Id, s2Id, s3Id, s4Id}), isEmpty);
      expect(toggleAll(four, {s1Id, s2Id}), {s1Id, s2Id, s3Id, s4Id});
      expect(toggleAll(four, {}), {s1Id, s2Id, s3Id, s4Id});
    });

    test('отмечены ли все', () {
      expect(isAllSelected(two, {s1Id, s2Id}), isTrue);
      expect(isAllSelected(two, {s1Id}), isFalse);
      expect(isAllSelected(two, {}), isFalse);
      expect(isAllSelected(dims(0), {}), isFalse);
    });
  });

  group('подпись', () {
    test('все магазины: пустой и полный наборы', () {
      expect(selectionLabel(four, {}), 'Все магазины');
      expect(selectionLabel(four, {s1Id, s2Id, s3Id, s4Id}), 'Все магазины');
    });

    test('один магазин — его название', () {
      expect(selectionLabel(four, {s3Id}), 'Магазин №3 (пр. Образцовый)');
    });

    test('несколько: «N магазина» и «N магазинов»', () {
      expect(selectionLabel(four, {s1Id, s2Id}), '2 магазина');
      expect(selectionLabel(four, {s1Id, s2Id, s3Id}), '3 магазина');
      final five = Dimensions.fromJson({
        ...dimensionsJson(storeCount: 4),
        'stores': [
          ...(dimensionsJson(storeCount: 4)['stores']! as List<Object?>),
          {
            ...(dimensionsJson(storeCount: 1)['stores']! as List<Object?>)
                    .single!
                as Map<String, Object?>,
            'id': '55555555-5555-4555-8555-555555555555',
          },
        ],
      });
      final ids = {for (final s in five.stores) s.id};
      expect(five.stores, hasLength(5));
      expect(selectionLabel(five, ids.take(4).toSet()), '4 магазина');
    });

    test('чужой идентификатор не попадает в подпись', () {
      expect(selectionLabel(two, {s1Id, 'чужой'}), 'Магазин №1 (ул. Тестовая)');
    });
  });

  group('статус магазина', () {
    test('работает и закрыт с датой в виде дд.мм.гггг', () {
      expect(storeStatus(four.stores[0]), 'работает');
      expect(storeStatus(four.stores[1]), 'закрыт 31.05.2026');
      expect(storeStatus(four.stores[3]), 'закрыт 31.12.2025');
    });

    test('день и месяц с нулём впереди', () {
      final s = StoreInfo.fromJson({
        ...(dimensionsJson(storeCount: 1)['stores']! as List<Object?>).single!
            as Map<String, Object?>,
        'closed_on': '2026-03-07',
      });
      expect(s.closedOn, CalendarDate(2026, 3, 7));
      expect(storeStatus(s), 'закрыт 07.03.2026');
    });
  });

  test('выбор есть из чего, только если магазинов два и больше', () {
    expect(dims(1).hasChoice, isFalse);
    expect(dims(2).hasChoice, isTrue);
    expect(
      Dimensions.fromJson(dimensionsJson(hasSplit: false)).hasChoice,
      isFalse,
    );
    expect(const Dimensions.empty().hasChoice, isFalse);
  });
}
