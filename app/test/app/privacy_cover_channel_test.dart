import 'package:app/app/privacy_cover_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.ibrahim.assistant/privacy_cover');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('вызывает метод release на канале нативной крышки', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });

    await releasePrivacyCover();

    expect(calls, ['release']);
  });

  test('ошибка платформы не пробрасывается', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'boom');
    });

    await releasePrivacyCover();
  });

  test('на платформе без канала ничего не происходит', () async {
    await releasePrivacyCover();
  });
}
