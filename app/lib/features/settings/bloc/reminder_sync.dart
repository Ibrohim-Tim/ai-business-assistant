import 'dart:async';

import '../../../core/network/api_error.dart';
import '../../../core/notifications/reminder_scheduler.dart';
import '../../../core/storage/settings_store.dart';
import '../../../core/time/app_clock.dart';
import '../../auth/bloc/auth_cubit.dart';
import '../../auth/bloc/auth_state.dart';
import '../../deadlines/data/deadlines_models.dart' show DeadlineItem;
import '../../messages/data/messages_api.dart';
import '../domain/reminder_plan.dart';
import '../data/reminder_prefs.dart';
import 'reminder_prefs_cubit.dart';
import 'settings_cubit.dart';

/// Держит локальные напоминания о сроках в согласии с настройками и данными. Пересчитывает расписание (снимает свои и ставит
/// заново), когда: вход выполнен (`AuthAuthenticated`), сменились «Напоминания» или «Скрывать суммы». Когда сессия кончилась
/// (`AuthNeedsCode`: выход, `401`, стирание данных входа), снимает все напоминания: в них данные компании. Блокировка по таймеру
/// напоминания не снимает. Ошибки данных и канала молча пропускаются: напоминание не должно мешать работе.
class ReminderSync {
  ReminderSync({
    required this._auth,
    required this._settings,
    required this._messages,
    this.prefs,
    required this.scheduler,
    required this._clock,
  });

  final AuthCubit _auth;
  final SettingsCubit _settings;

  /// Сообщения реестра с датой (экран `deadlines`): напоминания ставятся из них, а не из отдельного списка. `null`: сборка без реестра.
  final MessagesApi? _messages;
  final AppClock _clock;
  final ReminderScheduler scheduler;

  /// Личные настройки сроков (экран «Налоговый календарь»): их смена пересчитывает расписание; `null` — личных настроек нет.
  final ReminderPrefsCubit? prefs;

  StreamSubscription<AuthState>? _authSub;
  StreamSubscription<AppSettings>? _settingsSub;
  StreamSubscription<Map<String, PersonalReminder>>? _prefsSub;
  ReminderChoice _lastChoice = ReminderChoice.off;
  bool _lastHide = false;
  bool _running = false;
  bool _again = false;
  bool _started = false;

  /// Начинает слушать вход и настройки; сразу сверяет расписание с текущим состоянием.
  void start() {
    if (_started) return;
    _started = true;
    _lastChoice = _settings.state.reminders;
    _lastHide = _settings.state.hideAmounts;
    _authSub = _auth.stream.listen(_onAuth);
    _settingsSub = _settings.stream.listen(_onSettings);
    _prefsSub = prefs?.stream.listen((_) => unawaited(sync()));
    if (_auth.state is AuthAuthenticated) unawaited(sync());
  }

  Future<void> dispose() async {
    await _authSub?.cancel();
    await _settingsSub?.cancel();
    await _prefsSub?.cancel();
  }

  void _onAuth(AuthState state) {
    if (state is AuthAuthenticated) {
      unawaited(sync());
    } else if (state is AuthNeedsCode) {
      unawaited(_safe(scheduler.cancelAll));
    }
  }

  void _onSettings(AppSettings s) {
    if (s.reminders == _lastChoice && s.hideAmounts == _lastHide) return;
    _lastChoice = s.reminders;
    _lastHide = s.hideAmounts;
    unawaited(sync());
  }

  /// Просит у системы разрешение; нужен перед включением напоминаний.
  Future<ReminderPermission> requestPermission() =>
      scheduler.requestPermission();

  /// Пересчитывает расписание. Параллельные вызовы схлопываются: после текущего выполняется ровно один повторный.
  Future<void> sync() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        await _syncOnce();
      } while (_again);
    } finally {
      _running = false;
    }
  }

  Future<void> _syncOnce() async {
    final choice = _settings.state.reminders;
    final personal = prefs?.state ?? const <String, PersonalReminder>{};
    // выключен общий выбор и нет ни одного личного «включено»: запрашивать нечего, свои напоминания снимаются
    if (!choice.enabled && !personal.values.any((p) => p.on)) {
      await _safe(scheduler.cancelAll);
      return;
    }
    if (_auth.state is! AuthAuthenticated) return;
    final messages = _messages;
    if (messages == null) return;
    try {
      final due = await messages.screen('deadlines', all: true);
      final items = [
        for (final m in due.items)
          if (m.dueDate != null && m.title != null)
            DeadlineItem(
              title: m.title!,
              dueDate: m.dueDate!,
              amountKopecks: m.amountKopecks,
              daysUntilDue: null,
              isNearest: false,
            ),
      ];
      final plan = planReminders(
        items: items,
        daysBefore: choice.days,
        now: _clock.now(),
        hideAmounts: _settings.state.hideAmounts,
        personal: personal,
      );
      await scheduler.schedule(plan);
      // личные настройки сроков, которых больше нет в данных, удаляются (дату срока поменяли или срок прошёл); пустой ответ данных
      // не трогает: «сроков нет» бывает и при временно отсутствующей дате данных
      if (items.isNotEmpty) {
        await prefs?.prune({
          for (final i in items) deadlineKey(i.title, i.dueDate),
        });
      }
    } on ApiAccessClosed {
      // сессия или подписка закрыты: экран уже уходит, прежние напоминания остаются до конца сессии
    } on Object {
      // нет данных: прежнее расписание остаётся
    }
  }

  Future<void> _safe(Future<void> Function() f) async {
    try {
      await f();
    } on Object {
      // не удалось снять: следующая синхронизация повторит
    }
  }
}
