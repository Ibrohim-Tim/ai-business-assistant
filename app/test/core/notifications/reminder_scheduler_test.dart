import 'package:app/core/notifications/reminder_scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// Канал к нативным уведомлениям: что уходит в канал и как читаются ответы и сбои.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel(
    MethodChannelReminderScheduler.reminderChannelName,
  );
  final scheduler = MethodChannelReminderScheduler();
  final calls = <MethodCall>[];

  void answer(Future<Object?> Function(MethodCall) handler) =>
      messenger.setMockMethodCallHandler(channel, (call) {
        calls.add(call);
        return handler(call);
      });

  setUp(calls.clear);
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('имя канала то же, что в AppDelegate.swift', () {
    expect(
      MethodChannelReminderScheduler.reminderChannelName,
      'com.ibrahim.assistant/reminders',
    );
  });

  test('разрешение: granted и всё остальное', () async {
    answer((_) async => 'granted');
    expect(await scheduler.requestPermission(), ReminderPermission.granted);
    answer((_) async => 'denied');
    expect(await scheduler.requestPermission(), ReminderPermission.denied);
    answer((_) async => null);
    expect(await scheduler.requestPermission(), ReminderPermission.denied);
    answer((_) async => throw PlatformException(code: 'x'));
    expect(await scheduler.requestPermission(), ReminderPermission.denied);
  });

  test('платформа без канала: «недоступно», остальное молча', () async {
    messenger.setMockMethodCallHandler(channel, null);
    expect(await scheduler.requestPermission(), ReminderPermission.unavailable);
    await scheduler.schedule(const []);
    await scheduler.cancelAll();
  });

  test('schedule передаёт список с полями id, fireAtMs, title, body', () async {
    answer((_) async => null);
    await scheduler.schedule(const [
      PlannedReminder(
        id: 'niysa.reminder.a',
        fireAtUtcMs: 1790000000000,
        title: 'Срок',
        body: 'Срок 6 октября',
      ),
    ]);
    expect(calls.single.method, 'schedule');
    expect(calls.single.arguments, [
      {
        'id': 'niysa.reminder.a',
        'fireAtMs': 1790000000000,
        'title': 'Срок',
        'body': 'Срок 6 октября',
      },
    ]);
  });

  test(
    'cancelAll вызывает свой метод; сбой системы не пробрасывается',
    () async {
      answer((_) async => throw PlatformException(code: 'x'));
      await scheduler.cancelAll();
      await scheduler.schedule(const []);
      expect(calls.map((c) => c.method), ['cancelAll', 'schedule']);
    },
  );

  test('toString не раскрывает тексты', () {
    const r = PlannedReminder(
      id: 'i',
      fireAtUtcMs: 1,
      title: 'Секрет',
      body: '380 000 ₽',
    );
    expect(r.toString(), isNot(contains('Секрет')));
    expect(r.toString(), isNot(contains('380')));
  });

  test('NoReminderScheduler: «недоступно», ничего не делает', () async {
    const s = NoReminderScheduler();
    expect(await s.requestPermission(), ReminderPermission.unavailable);
    await s.schedule(const []);
    await s.cancelAll();
  });
}
