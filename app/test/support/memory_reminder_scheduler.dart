import 'package:app/core/notifications/reminder_scheduler.dart';

/// Поддельные уведомления телефона: что поставлено сейчас и сколько раз что вызывали.
class MemoryReminderScheduler implements ReminderScheduler {
  MemoryReminderScheduler({this.permission = ReminderPermission.granted});

  ReminderPermission permission;
  List<PlannedReminder> scheduled = [];
  int schedules = 0;
  int cancels = 0;
  int permissionRequests = 0;

  @override
  Future<ReminderPermission> requestPermission() async {
    permissionRequests++;
    return permission;
  }

  @override
  Future<void> schedule(List<PlannedReminder> reminders) async {
    schedules++;
    scheduled = List.of(reminders);
  }

  @override
  Future<void> cancelAll() async {
    cancels++;
    scheduled = [];
  }
}
