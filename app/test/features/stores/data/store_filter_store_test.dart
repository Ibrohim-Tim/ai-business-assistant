import 'package:app/features/stores/data/store_scope.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Выбор магазина общего фильтра помнится на устройстве; пустое и нечитаемое значение даёт «все магазины».
void main() {
  test('запись и чтение круг; сброс стирает ключ', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SharedPrefsStoreFilterStore();
    expect(await store.read(), isNull);
    await store.write('11111111-1111-4111-8111-111111111111');
    expect(await store.read(), '11111111-1111-4111-8111-111111111111');
    expect(
      (await SharedPreferences.getInstance()).getString(storeFilterKey),
      '11111111-1111-4111-8111-111111111111',
    );
    await store.write(null);
    expect(await store.read(), isNull);
    expect(
      (await SharedPreferences.getInstance()).containsKey(storeFilterKey),
      isFalse,
    );
  });

  test('ключ записан в формате настроек устройства', () {
    expect(storeFilterKey, 'settings_store_filter_v1');
  });

  test('пустая строка читается как «все магазины»', () async {
    SharedPreferences.setMockInitialValues({storeFilterKey: ''});
    expect(await SharedPrefsStoreFilterStore().read(), isNull);
  });

  test('значение другого типа читается как «все магазины»', () async {
    SharedPreferences.setMockInitialValues({storeFilterKey: 5});
    expect(await SharedPrefsStoreFilterStore().read(), isNull);
  });

  test('память: запись и чтение', () async {
    final store = MemoryStoreFilterStore();
    await store.write('x');
    expect(await store.read(), 'x');
  });
}
