import 'package:app/features/stores/data/store_scope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Выбор магазинов общего фильтра помнится на устройстве; пустое и нечитаемое значение даёт «все магазины».

const a = '11111111-1111-4111-8111-111111111111';
const b = '22222222-2222-4222-8222-222222222222';

void main() {
  test('запись и чтение круг; сброс стирает ключ', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SharedPrefsStoreFilterStore();
    expect(await store.read(), isEmpty);
    await store.write({a});
    expect(await store.read(), {a});
    expect(
      (await SharedPreferences.getInstance()).getString(storeFilterKey),
      a,
    );
    await store.write({});
    expect(await store.read(), isEmpty);
    expect(
      (await SharedPreferences.getInstance()).containsKey(storeFilterKey),
      isFalse,
    );
  });

  test('несколько магазинов: запись по возрастанию через запятую', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SharedPrefsStoreFilterStore();
    await store.write({b, a});
    expect(
      (await SharedPreferences.getInstance()).getString(storeFilterKey),
      '$a,$b',
    );
    expect(await store.read(), {a, b});
  });

  test(
    'значение прежней версии (один идентификатор) читается как набор из одного',
    () async {
      SharedPreferences.setMockInitialValues({storeFilterKey: a});
      expect(await SharedPrefsStoreFilterStore().read(), {a});
    },
  );

  test('пробелы и пустые части отбрасываются', () async {
    SharedPreferences.setMockInitialValues({storeFilterKey: ' $a ,, $b,'});
    expect(await SharedPrefsStoreFilterStore().read(), {a, b});
  });

  test('ключ записан в формате настроек устройства', () {
    expect(storeFilterKey, 'settings_store_filter_v1');
  });

  test('пустая строка читается как «все магазины»', () async {
    SharedPreferences.setMockInitialValues({storeFilterKey: ''});
    expect(await SharedPrefsStoreFilterStore().read(), isEmpty);
  });

  test('значение другого типа читается как «все магазины»', () async {
    SharedPreferences.setMockInitialValues({storeFilterKey: 5});
    expect(await SharedPrefsStoreFilterStore().read(), isEmpty);
  });

  test('запрос: пусто — параметра нет, иначе по возрастанию', () {
    expect(storeIdsQuery({}), isNull);
    expect(storeIdsQuery({b, a}), '$a,$b');
    expect(StoreScope().query, isNull);
    expect((StoreScope()..ids = {b}).query, b);
  });

  test('память: запись и чтение', () async {
    final store = MemoryStoreFilterStore();
    await store.write({'x'});
    expect(await store.read(), {'x'});
  });
}
