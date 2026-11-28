import 'package:flutter/foundation.dart';

/// Включён ли диагностический журнал заставки (`--dart-define=COVER_LOG=true`). Без флага журнала нет совсем: ни печати, ни вызовов
/// нативной стороны.
const bool coverLogEnabled = bool.fromEnvironment('COVER_LOG');

/// Диагностический журнал `[COVER]`: время в миллисекундах от первого события и короткое сообщение (тип состояния, значение
/// публикации, событие сцены или нативной заставки). В сообщения НЕ попадают имя, `props` состояний, коды и токены: только типы и
/// флаги. Нужен, чтобы по записи с телефона понять, что видел экран в момент возврата из фона.
///
/// ЕДИНСТВЕННОЕ место в `lib/`, где разрешена печать (`debugPrint`); охрана `test/core/no_secret_output_test.dart` держит это.
class CoverLog {
  CoverLog({
    required this.enabled,
    void Function(String line)? sink,
    Stopwatch? stopwatch,
  }) : _sink = sink ?? _print,
       _watch = stopwatch ?? Stopwatch();

  final bool enabled;
  final void Function(String) _sink;
  final Stopwatch _watch;

  static void _print(String line) => debugPrint(line);

  /// Пишет строку `[COVER] +<мс>ms <источник> <сообщение>`; без флага ничего не делает.
  void log(String source, String message) {
    if (!enabled) return;
    if (!_watch.isRunning) _watch.start();
    _sink('[COVER] +${_watch.elapsedMilliseconds}ms $source $message');
  }

  /// Строка с временем, пришедшим снаружи (нативные события): [nativeMs] приведено к часам журнала.
  void logAt(String source, String message, int ms) {
    if (!enabled) return;
    _sink('[COVER] +${ms}ms $source $message');
  }

  /// Миллисекунды журнала сейчас.
  int get nowMs {
    if (!_watch.isRunning) _watch.start();
    return _watch.elapsedMilliseconds;
  }
}

/// Журнал приложения: включается только флагом.
final CoverLog coverLog = CoverLog(enabled: coverLogEnabled);
