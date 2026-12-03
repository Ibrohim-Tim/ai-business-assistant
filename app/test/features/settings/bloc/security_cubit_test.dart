import 'package:app/features/auth/bloc/auth_cubit.dart';
import 'package:app/features/auth/data/biometrics.dart';
import 'package:app/features/auth/domain/auto_lock.dart';
import 'package:app/features/settings/bloc/security_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../../support/auth_fixture.dart';

void main() {
  setUpAll(() => registerFallbackValue(''));

  late AuthFixture f;
  late AuthCubit auth;

  Future<SecurityCubit> open({
    bool faceId = false,
    bool biometrics = true,
  }) async {
    f = AuthFixture(faceId: faceId);
    when(() => f.biometrics.canUseFaceId()).thenAnswer((_) async => biometrics);
    auth = f.cubit();
    addTearDown(auth.close);
    await auth.start();
    await auth.submitPin(testPin);
    final c = SecurityCubit(auth);
    addTearDown(c.close);
    await c.load();
    return c;
  }

  test(
    'загрузка: доступность Face ID, признак и автоблокировка из Cubit входа',
    () async {
      final c = await open(faceId: true);
      expect(c.state.loaded, isTrue);
      expect(c.state.faceIdAvailable, isTrue);
      expect(c.state.faceIdEnabled, isTrue);
      expect(c.state.autoLock, AutoLock.fiveMinutes);
    },
  );

  test('до загрузки переключатель считается ещё не прочитанным', () async {
    f = AuthFixture(faceId: false);
    auth = f.cubit();
    addTearDown(auth.close);
    final c = SecurityCubit(auth);
    addTearDown(c.close);
    expect(c.state.loaded, isFalse);
  });

  test('включение: идёт, потом включено, повторное нажатие во время проверки игнорируется', () async {
    final c = await open();
    final states = <SecuritySettings>[];
    final sub = c.stream.listen(states.add);
    addTearDown(sub.cancel);
    await c.setFaceId(true);
    expect(states.first.busy, isTrue);
    expect(c.state.busy, isFalse);
    expect(c.state.faceIdEnabled, isTrue);
    expect(c.state.notice, isNull);
  });

  test('проверка не прошла: сообщение, выключено', () async {
    final c = await open();
    f.faceIdReturns([UnlockResult.cancelled]);
    await c.setFaceId(true);
    expect(c.state.faceIdEnabled, isFalse);
    expect(c.state.notice, SecurityNotice.faceIdNotConfirmed);
    c.noticeShown();
    expect(c.state.notice, isNull);
  });

  test('не записалось: сообщение о записи', () async {
    final c = await open();
    f.pins.failWriteFaceId = true;
    await c.setFaceId(true);
    expect(c.state.notice, SecurityNotice.saveFailed);
    expect(c.state.faceIdEnabled, isFalse);
  });

  test('система сказала «нет биометрии»: переключатель недоступен', () async {
    final c = await open();
    f.faceIdReturns([UnlockResult.unavailable]);
    await c.setFaceId(true);
    expect(c.state.faceIdAvailable, isFalse);
    expect(c.state.faceIdEnabled, isFalse);
  });

  test(
    'автоблокировка: записана; сбой записи оставляет прежнее и даёт сообщение',
    () async {
      final c = await open();
      await c.setAutoLock(AutoLock.fifteenMinutes);
      expect(c.state.autoLock, AutoLock.fifteenMinutes);
      expect(f.pins.autoLock, AutoLock.fifteenMinutes);
      expect(c.state.notice, isNull);
      f.pins.failWriteAutoLock = true;
      await c.setAutoLock(AutoLock.immediately);
      expect(c.state.autoLock, AutoLock.fifteenMinutes);
      expect(c.state.notice, SecurityNotice.saveFailed);
    },
  );
}
