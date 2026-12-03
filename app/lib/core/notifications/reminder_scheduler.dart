import 'package:flutter/services.dart';

/// Одно напоминание, которое ставится в систему: [id] стабилен для одного срока, [fireAtUtcMs] — момент показа (мс от эпохи, UTC).
class PlannedReminder {
  const PlannedReminder({
    required this.id,
    required this.fireAtUtcMs,
    required this.title,
    required this.body,
  });

  final String id;
  final int fireAtUtcMs;
  final String title;
  final String body;

  @override
  bool operator ==(Object other) =>
      other is PlannedReminder &&
      other.id == id &&
      other.fireAtUtcMs == fireAtUtcMs &&
      other.title == title &&
      other.body == body;

  @override
  int get hashCode => Object.hash(id, fireAtUtcMs, title, body);

  // В журналы и отладку тексты напоминаний (в них могут быть суммы) не попадают.
  @override
  String toString() => 'PlannedReminder($id, $fireAtUtcMs)';
}

/// Ответ системы на просьбу о разрешении.
enum ReminderPermission {
  granted,
  denied,

  /// На платформе нет локальных уведомлений (тесты, Android без реализации).
  unavailable,
}

/// Локальные уведомления телефона. Ставит только свои напоминания и не трогает чужие.
abstract interface class ReminderScheduler {
  /// Просит разрешение у системы (окно появляется один раз; потом возвращает сохранённый ответ).
  Future<ReminderPermission> requestPermission();

  /// Заменяет ВСЕ свои запланированные напоминания переданными.
  Future<void> schedule(List<PlannedReminder> reminders);

  /// Снимает все свои запланированные напоминания.
  Future<void> cancelAll();
}

/// Платформа без локальных уведомлений: ничего не ставит.
class NoReminderScheduler implements ReminderScheduler {
  const NoReminderScheduler();

  @override
  Future<ReminderPermission> requestPermission() async =>
      ReminderPermission.unavailable;

  @override
  Future<void> schedule(List<PlannedReminder> reminders) async {}

  @override
  Future<void> cancelAll() async {}
}

/// Канал к нативной части (`ios/Runner/AppDelegate.swift`, `UNUserNotificationCenter`). Ошибки канала не пробрасываются:
/// напоминание не должно ломать работу приложения.
class MethodChannelReminderScheduler implements ReminderScheduler {
  MethodChannelReminderScheduler([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel(reminderChannelName);

  static const String reminderChannelName = 'com.ibrahim.assistant/reminders';

  final MethodChannel _channel;

  @override
  Future<ReminderPermission> requestPermission() async {
    try {
      final answer = await _channel.invokeMethod<String>('requestPermission');
      return answer == 'granted'
          ? ReminderPermission.granted
          : ReminderPermission.denied;
    } on MissingPluginException {
      return ReminderPermission.unavailable;
    } on PlatformException {
      return ReminderPermission.denied;
    }
  }

  @override
  Future<void> schedule(List<PlannedReminder> reminders) async {
    try {
      await _channel.invokeMethod<void>('schedule', [
        for (final r in reminders)
          {
            'id': r.id,
            'fireAtMs': r.fireAtUtcMs,
            'title': r.title,
            'body': r.body,
          },
      ]);
    } on MissingPluginException {
      // платформа без уведомлений
    } on PlatformException {
      // система не приняла: следующая синхронизация повторит
    }
  }

  @override
  Future<void> cancelAll() async {
    try {
      await _channel.invokeMethod<void>('cancelAll');
    } on MissingPluginException {
      // платформа без уведомлений
    } on PlatformException {
      // нечего снимать
    }
  }
}
