import 'dart:math' as math;

import 'package:flutter/painting.dart' show TextScaler;

import '../../../core/storage/settings_store.dart';

/// Предел итогового масштаба текста: максимум системного масштаба iOS (экраны проверены до него).
const double maxAppTextScale = 3.1176;

/// Масштаб текста приложения: системный масштаб, умноженный на множитель выбранного размера, не больше [maxAppTextScale] и не меньше
/// системного. «Как в системе» возвращает системный масштаб без изменений. Нелинейные системные масштабы (Android) заменяются линейным
/// по размеру 100.
TextScaler composeTextScaler(TextScaler system, TextSizeChoice choice) {
  if (choice == TextSizeChoice.system) return system;
  final base = system.scale(100) / 100;
  final scaled = math.min(maxAppTextScale, base * choice.factor);
  return TextScaler.linear(math.max(base, scaled));
}
