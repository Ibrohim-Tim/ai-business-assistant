import 'package:app/core/storage/pin_store.dart';
import 'package:app/features/auth/domain/auto_lock.dart';
import 'package:app/features/auth/domain/pin_hasher.dart';

/// Поддельное хранилище кода входа для тестов: значения в памяти, сбои включаются по операциям, журнал обращений для проверок
/// порядка. Значения (запись, счётчик) в журнал не попадают.
class FakePinStore implements PinStore {
  FakePinStore({
    this.record,
    this.failures = 0,
    this.pauseUntil,
    this.faceId = false,
    this.autoLock = AutoLock.byDefault,
  });

  PinRecord? record;
  int failures;
  DateTime? pauseUntil;
  bool faceId;
  AutoLock autoLock;

  bool failRead = false;
  bool failWriteRecord = false;
  bool failWriteFailures = false;
  bool failWritePause = false;
  bool failWriteFaceId = false;
  bool failWriteAutoLock = false;
  bool failDelete = false;

  /// Журнал: `readRecord`, `writeRecord`, `readFailures`, `writeFailures:<n>`, `writePause`, `writeFaceId:<on|off>`, `writeAutoLock:<код>`, `deleteAll`.
  final List<String> calls = [];

  int count(String call) => calls.where((c) => c == call).length;

  /// Всё стёрто (стирание не закончилось сбоем).
  bool get isEmpty =>
      record == null &&
      failures == 0 &&
      pauseUntil == null &&
      !faceId &&
      autoLock == AutoLock.byDefault;

  @override
  Future<PinRecord?> readRecord() async {
    calls.add('readRecord');
    if (failRead) throw const PinStoreException(PinStoreOperation.read);
    return record;
  }

  @override
  Future<void> writeRecord(PinRecord value) async {
    calls.add('writeRecord');
    if (failWriteRecord) {
      throw const PinStoreException(PinStoreOperation.write);
    }
    record = value;
  }

  @override
  Future<int> readFailures() async {
    calls.add('readFailures');
    if (failRead) throw const PinStoreException(PinStoreOperation.read);
    return failures;
  }

  @override
  Future<void> writeFailures(int value) async {
    calls.add('writeFailures:$value');
    if (failWriteFailures) {
      throw const PinStoreException(PinStoreOperation.write);
    }
    failures = value;
  }

  @override
  Future<DateTime?> readPauseUntil() async {
    calls.add('readPause');
    if (failRead) throw const PinStoreException(PinStoreOperation.read);
    return pauseUntil;
  }

  @override
  Future<void> writePauseUntil(DateTime? until) async {
    calls.add('writePause');
    if (failWritePause) throw const PinStoreException(PinStoreOperation.write);
    pauseUntil = until;
  }

  @override
  Future<bool> readFaceId() async {
    calls.add('readFaceId');
    if (failRead) throw const PinStoreException(PinStoreOperation.read);
    return faceId;
  }

  @override
  Future<void> writeFaceId(bool enabled) async {
    calls.add('writeFaceId:${enabled ? 'on' : 'off'}');
    if (failWriteFaceId) {
      throw const PinStoreException(PinStoreOperation.write);
    }
    faceId = enabled;
  }

  @override
  Future<AutoLock> readAutoLock() async {
    calls.add('readAutoLock');
    if (failRead) throw const PinStoreException(PinStoreOperation.read);
    return autoLock;
  }

  @override
  Future<void> writeAutoLock(AutoLock value) async {
    calls.add('writeAutoLock:${value.code}');
    if (failWriteAutoLock) {
      throw const PinStoreException(PinStoreOperation.write);
    }
    autoLock = value;
  }

  @override
  Future<void> deleteAll() async {
    calls.add('deleteAll');
    if (failDelete) throw const PinStoreException(PinStoreOperation.delete);
    record = null;
    failures = 0;
    pauseUntil = null;
    faceId = false;
    autoLock = AutoLock.byDefault;
  }
}
