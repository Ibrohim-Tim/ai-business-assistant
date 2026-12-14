import 'package:shared_preferences/shared_preferences.dart';

/// Выбранный магазин, который читает слой запросов («Расходы» добавляют `store_id`). Один объект на приложение: пишет его только
/// `StoreFilterCubit`, читает `ExpensesApi`. Пусто — все магазины.
class StoreScope {
  String? id;
}

/// Где выбор магазина помнится на устройстве (`shared_preferences`, ключ `settings_store_filter_v1`). Нечитаемое значение даёт «все магазины»;
/// сбой записи значение не откатывает: выбор действует до закрытия приложения.
abstract class StoreFilterStore {
  Future<String?> read();
  Future<void> write(String? id);
}

const String storeFilterKey = 'settings_store_filter_v1';

class SharedPrefsStoreFilterStore implements StoreFilterStore {
  @override
  Future<String?> read() async {
    try {
      final value = (await SharedPreferences.getInstance()).getString(
        storeFilterKey,
      );
      return value == null || value.isEmpty ? null : value;
    } on Object {
      return null;
    }
  }

  @override
  Future<void> write(String? id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (id == null) {
        await prefs.remove(storeFilterKey);
      } else {
        await prefs.setString(storeFilterKey, id);
      }
    } on Object {
      // выбор действует до закрытия приложения
    }
  }
}

class MemoryStoreFilterStore implements StoreFilterStore {
  MemoryStoreFilterStore([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String? id) async => value = id;
}
