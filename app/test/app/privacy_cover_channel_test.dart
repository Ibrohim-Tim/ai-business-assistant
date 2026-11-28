import 'package:app/app/privacy_cover_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.ibrahim.assistant/privacy_cover');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('вызывает метод screenShown на канале нативной крышки', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });

    await confirmCoverScreenShown();

    expect(calls, ['screenShown']);
  });

  test('ошибка платформы не пробрасывается', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'boom');
    });

    await confirmCoverScreenShown();
  });

  test('на платформе без канала ничего не происходит', () async {
    // общая настройка тестов ставит заглушку канала; здесь канала нет совсем
    messenger.setMockMethodCallHandler(channel, null);
    await confirmCoverScreenShown();
  });

  for (final value in [true, false]) {
    test('setSensitive($value): метод и булево значение на канале', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });

      await publishCoverSensitive(value);

      expect(calls, hasLength(1));
      expect(calls.single.method, 'setSensitive');
      expect(calls.single.arguments, value);
    });
  }

  test(
    'setSensitive: ошибка платформы и нет канала не пробрасываются',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'boom');
      });
      await publishCoverSensitive(true);
      messenger.setMockMethodCallHandler(channel, null);
      await publishCoverSensitive(false);
    },
  );
}
