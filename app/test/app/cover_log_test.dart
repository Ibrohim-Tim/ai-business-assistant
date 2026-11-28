import 'package:app/app/cover_log.dart';
import 'package:app/app/privacy_cover_channel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// Диагностический журнал `[COVER]` (--dart-define=COVER_LOG=true): без флага журнала нет совсем, с флагом строки с временем в
// миллисекундах и только типами событий (без имён, props и кодов).

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.ibrahim.assistant/privacy_cover');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('в тестах флаг не задан: журнал выключен', () {
    expect(coverLogEnabled, isFalse);
    expect(coverLog.enabled, isFalse);
  });

  test('без флага ничего не пишется', () {
    final lines = <String>[];
    CoverLog(enabled: false, sink: lines.add)
      ..log('dart', 'state AuthLocked')
      ..logAt('native', 'placed deactivate', 5);
    expect(lines, isEmpty);
  });

  test('с флагом: строка [COVER] +время источник сообщение', () {
    final lines = <String>[];
    final log = CoverLog(enabled: true, sink: lines.add);
    log.log('dart', 'state AuthLocked');
    log.logAt('native', 'placed deactivate', 42);
    expect(lines, hasLength(2));
    expect(
      lines[0],
      matches(RegExp(r'^\[COVER\] \+\d+ms dart state AuthLocked$')),
    );
    expect(lines[1], '[COVER] +42ms native placed deactivate');
  });

  test(
    'startCoverLogging без флага не обращается к нативной стороне',
    () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls++;
        return null;
      });
      await startCoverLogging(CoverLog(enabled: false, sink: (_) {}));
      expect(calls, 0);
    },
  );

  test('startCoverLogging с флагом включает журнал и печатает события нативной стороны', () async {
    final lines = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setLogging') {
        expect(call.arguments, isTrue);
        return 1000.0;
      }
      return null;
    });
    final log = CoverLog(enabled: true, sink: lines.add);
    await startCoverLogging(log);
    expect(lines.single, endsWith('dart logging on'));
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('coverEvent', {
          'event': 'placed',
          'reason': 'deactivate',
          'ms': 1005.0,
        }),
      ),
      (_) {},
    );
    expect(lines.last, contains('native placed deactivate'));
    expect(lines.last, startsWith('[COVER] +'));
  });
}
