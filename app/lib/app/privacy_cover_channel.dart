import 'package:flutter/services.dart';

const _channel = MethodChannel('com.ibrahim.assistant/privacy_cover');

/// Сообщает нативной крышке (`PrivacyCover` в `ios/Runner/AppDelegate.swift`), что Flutter уже нарисовал
/// кадр после возврата в приложение, и крышку можно снимать.
///
/// iOS убирает крышку, когда сцена снова активна, а Dart узнаёт об этом позже и решает про блокировку
/// ещё позже; всё это время на экране остаётся последний кадр Flutter, то есть «Обзор» с данными.
/// Поэтому крышка остаётся, пока не придёт этот вызов (или не сработает запасной тайм-аут на стороне iOS).
///
/// Ошибки канала молча игнорируются: на платформе без этого канала (тесты, Android) снимать нечего.
Future<void> releasePrivacyCover() async {
  try {
    await _channel.invokeMethod<void>('release');
  } on PlatformException {
    // крышку снимет запасной тайм-аут
  } on MissingPluginException {
    // платформа без нативной крышки
  }
}
