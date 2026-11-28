import 'package:app/core/storage/first_name_store.dart';

/// Поддельное хранилище имени для тестов: значение в памяти, сбои чтения, записи и удаления включаются по отдельности, журнал
/// обращений для проверок порядка. Имена только выдуманные.
class FakeFirstNameStore implements FirstNameStore {
  FakeFirstNameStore({this.value});

  /// Что сейчас лежит «в Keychain».
  String? value;

  bool failRead = false;
  bool failWrite = false;
  bool failDelete = false;

  /// Журнал обращений: `read`, `write`, `delete` (значения в него не попадают).
  final List<String> calls = [];

  int count(String call) => calls.where((c) => c == call).length;

  @override
  Future<String?> read() async {
    calls.add('read');
    if (failRead) {
      throw const FirstNameStoreException(FirstNameStoreOperation.read);
    }
    return value;
  }

  @override
  Future<void> write(String firstName) async {
    calls.add('write');
    if (failWrite) {
      throw const FirstNameStoreException(FirstNameStoreOperation.write);
    }
    value = firstName;
  }

  @override
  Future<void> delete() async {
    calls.add('delete');
    if (failDelete) {
      throw const FirstNameStoreException(FirstNameStoreOperation.delete);
    }
    value = null;
  }
}
