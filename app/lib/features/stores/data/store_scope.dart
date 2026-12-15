import 'package:shared_preferences/shared_preferences.dart';

/// Выбранные магазины, которые читает слой запросов (`store_ids`). Один объект на приложение: пишет его только `StoreFilterCubit`, читают
/// `ExpensesApi`, `ChartsApi`, `OverviewApi` и `StoresOverviewCubit`. Пусто — все магазины.
class StoreScope {
  Set<String> ids = const {};

  /// Значение `store_ids`: идентификаторы по возрастанию через запятую; `null`, когда выбраны все магазины (запрос прежний, без параметра).
  String? get query => storeIdsQuery(ids);
}

String? storeIdsQuery(Set<String> ids) =>
    ids.isEmpty ? null : (ids.toList()..sort()).join(',');

/// Где выбор магазинов помнится на устройстве (`shared_preferences`, ключ `settings_store_filter_v1`: идентификаторы через запятую; значение
/// прежней версии с одним идентификатором читается как набор из одного). Нечитаемое значение даёт «все магазины»; сбой записи значение
/// не откатывает: выбор действует до закрытия приложения.
abstract class StoreFilterStore {
  Future<Set<String>> read();
  Future<void> write(Set<String> ids);
}

const String storeFilterKey = 'settings_store_filter_v1';

Set<String> parseStoreIds(String? raw) {
  if (raw == null) return const {};
  final ids = {
    for (final part in raw.split(','))
      if (part.trim().isNotEmpty) part.trim(),
  };
  return ids;
}

class SharedPrefsStoreFilterStore implements StoreFilterStore {
  @override
  Future<Set<String>> read() async {
    try {
      return parseStoreIds(
        (await SharedPreferences.getInstance()).getString(storeFilterKey),
      );
    } on Object {
      return const {};
    }
  }

  @override
  Future<void> write(Set<String> ids) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = storeIdsQuery(ids);
      if (value == null) {
        await prefs.remove(storeFilterKey);
      } else {
        await prefs.setString(storeFilterKey, value);
      }
    } on Object {
      // выбор действует до закрытия приложения
    }
  }
}

class MemoryStoreFilterStore implements StoreFilterStore {
  MemoryStoreFilterStore([Set<String> initial = const {}])
    : value = {...initial};

  Set<String> value;

  @override
  Future<Set<String>> read() async => {...value};

  @override
  Future<void> write(Set<String> ids) async => value = {...ids};
}
