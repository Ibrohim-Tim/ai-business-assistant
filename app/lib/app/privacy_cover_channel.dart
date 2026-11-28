import 'package:flutter/services.dart';

import '../features/auth/bloc/auth_state.dart';
import 'cover_log.dart';

const _channel = MethodChannel('com.ibrahim.assistant/privacy_cover');

/// Подтверждает нативной крышке (`PrivacyCover` в `ios/Runner/AppDelegate.swift`), что кадр текущего экрана показан: приложение
/// активно (`resumed`), и после последней смены экрана или возврата прошло не меньше двух кадров (`app.dart`, `_confirmScreenAfterFrames`).
///
/// Крышка, поставленная при уходе сцены в неактивное состояние, снимается только когда выполнены оба условия: сцена активна
/// (нативная сторона знает сама) и пришло это подтверждение. Публикация «чувствительного экрана нет» (`setSensitive(false)`) крышку,
/// которую держит уход в фон, не снимает: система считает сцену активной позже, чем Flutter решает про блокировку, и пока сцена
/// неактивна, на экране остаётся последний кадр Flutter, то есть «Обзор» с данными (журнал телефона: крышка уходила на 212 мс раньше
/// активации). Запасной тайм-аут нативной стороны (1,5 с) снимает крышку, если подтверждения нет.
///
/// Ошибки канала молча игнорируются: на платформе без этого канала (тесты, Android) снимать нечего.
Future<void> confirmCoverScreenShown() async {
  try {
    await _channel.invokeMethod<void>('screenShown');
  } on PlatformException {
    // крышку снимет запасной тайм-аут
  } on MissingPluginException {
    // платформа без нативной крышки
  }
}

/// Виден ли экран, на котором могут быть чувствительные данные: крышка (блюр) нужна только над ним. Экран кода активации, «Обзор»
/// и «Оплата истекла»: да. Запуск, экран своего кода входа (создание, повтор, предложение Face ID и ввод при блокировке: на них
/// данных нет, цифры точками), «подключение» и «нет связи»: нет. Системный диалог Face ID — «уход из активного состояния», и без
/// этой карты он включал бы блюр поверх экрана блокировки.
///
/// [welcomeCovers]: поверх «Обзора» лежит приветствие (полное и короткое одинаково), оно непрозрачное и данные под ним не видны,
/// поэтому блюр над ним не нужен (диалог Face ID закрывается около секунды, и сцена всё это время неактивна). Признак снимается,
/// когда под приветствием начинают открываться данные: пропуск нажатием, конец шкалы, старт схлопывания. Он касается только
/// «Обзора» (`AuthAuthenticated`): остальные экраны приветствие не закрывает.
/// Switch без `default` по закрытому (`sealed`) типу: новое состояние без решения не соберётся.
bool isSensitiveState(AuthState state, {bool welcomeCovers = false}) {
  if (welcomeCovers && state is AuthAuthenticated) return false;
  return switch (state) {
    AuthNeedsCode() ||
    AuthAuthenticated() ||
    AuthSubscriptionInactive() => true,
    AuthStarting() ||
    AuthLocked() ||
    AuthCreatingPin() ||
    AuthConfirmingPin() ||
    AuthOfferingFaceId() ||
    AuthConnecting() ||
    AuthUnavailable() => false,
  };
}

/// Сообщает нативной крышке, виден ли чувствительный экран (метод `setSensitive`). Ошибки канала молча игнорируются: на платформе
/// без крышки (тесты, Android) сообщать некому.
Future<void> publishCoverSensitive(bool sensitive) async {
  try {
    await _channel.invokeMethod<void>('setSensitive', sensitive);
  } on PlatformException {
    // нативная сторона не приняла: крышку ставит и снимает прежнее поведение (уход из активного состояния, release, тайм-аут)
  } on MissingPluginException {
    // платформа без нативной крышки
  }
}

/// Включает журнал нативных событий заставки (только с `COVER_LOG`): нативная сторона присылает `coverEvent`, Dart их печатает через
/// [coverLog]; время нативных событий приводится к часам журнала по ответу `setLogging` (время устройства в мс на момент вызова).
Future<void> startCoverLogging([CoverLog? log]) async {
  final journal = log ?? coverLog;
  if (!journal.enabled) return;
  _channel.setMethodCallHandler((call) async {
    if (call.method != 'coverEvent') return;
    final args = call.arguments;
    if (args is! Map) return;
    final ms = args['ms'];
    final base = _nativeBase;
    final at = (ms is num && base != null)
        ? (base.$2 + (ms.toDouble() - base.$1).round()).clamp(0, 1 << 30)
        : journal.nowMs;
    journal.logAt('native', '${args['event']} ${args['reason']}', at);
  });
  try {
    final native = await _channel.invokeMethod<num>('setLogging', true);
    if (native != null) _nativeBase = (native.toDouble(), journal.nowMs);
    journal.log('dart', 'logging on');
  } on PlatformException {
    // нативной стороны нет
  } on MissingPluginException {
    // платформа без нативной заставки
  }
}

/// (время устройства в мс, время журнала в мс) на момент включения журнала.
(double, int)? _nativeBase;
