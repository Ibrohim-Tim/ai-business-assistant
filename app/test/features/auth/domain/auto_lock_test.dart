import 'package:app/features/auth/domain/auto_lock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('значения и коды закрытого списка не меняются', () {
    expect(
      {for (final v in AutoLock.values) v.code: v.after},
      {
        'now': Duration.zero,
        '1m': const Duration(minutes: 1),
        '5m': const Duration(minutes: 5),
        '15m': const Duration(minutes: 15),
      },
    );
    expect(AutoLock.byDefault, AutoLock.fiveMinutes);
  });

  test('нераспознанное значение читается как 5 минут', () {
    for (final raw in [null, '', 'never', '5M', 5, 'now ']) {
      expect(AutoLock.fromCode(raw), AutoLock.fiveMinutes, reason: '$raw');
    }
    for (final v in AutoLock.values) {
      expect(AutoLock.fromCode(v.code), v);
    }
  });

  group('locksAfter: границы', () {
    test('сразу: блокирует при любом уходе, даже нулевом', () {
      expect(AutoLock.immediately.locksAfter(Duration.zero), isTrue);
      expect(
        AutoLock.immediately.locksAfter(const Duration(milliseconds: 1)),
        isTrue,
      );
    });

    test('остальные: строго дольше срока, ровно срок не блокирует', () {
      for (final v in [
        AutoLock.oneMinute,
        AutoLock.fiveMinutes,
        AutoLock.fifteenMinutes,
      ]) {
        expect(v.locksAfter(v.after), isFalse, reason: '${v.code} ровно');
        expect(
          v.locksAfter(v.after + const Duration(milliseconds: 1)),
          isTrue,
          reason: '${v.code} чуть дольше',
        );
        expect(
          v.locksAfter(v.after - const Duration(milliseconds: 1)),
          isFalse,
          reason: '${v.code} чуть меньше',
        );
        expect(v.locksAfter(Duration.zero), isFalse);
      }
    });
  });
}
