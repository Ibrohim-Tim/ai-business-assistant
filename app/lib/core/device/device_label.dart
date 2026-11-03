import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

/// Длина `device_label` на сервере ограничена 64 символами.
const int maxDeviceLabelLength = 64;

final RegExp _spaces = RegExp(r'[\s\p{Z}]+', unicode: true);
final RegExp _invisible = RegExp(r'\p{C}', unicode: true);

/// Собирает название устройства для сервера: «платформа · модель». Только печатаемые знаки, не длиннее
/// [maxDeviceLabelLength] символов. Имя, заданное пользователем («iPhone Ивана»), сюда не попадает.
String buildDeviceLabel({required String platform, String? model}) {
  final cleaned = (model ?? '')
      .replaceAll(_spaces, ' ')
      .replaceAll(_invisible, '')
      .replaceAll(_spaces, ' ')
      .trim();
  final label = cleaned.isEmpty ? platform : '$platform · $cleaned';
  return String.fromCharCodes(label.runes.take(maxDeviceLabelLength)).trim();
}

/// Читает модель устройства из `device_info_plus` (только модель, поле `name` не трогается).
/// При любом сбое возвращает одно название платформы: название устройства необязательно.
Future<String> readDeviceLabel({
  Future<BaseDeviceInfo> Function()? deviceInfo,
  TargetPlatform? platform,
  Duration timeout = const Duration(seconds: 2),
}) async {
  final fallback = switch (platform ?? defaultTargetPlatform) {
    TargetPlatform.iOS => 'iOS',
    TargetPlatform.android => 'Android',
    _ => 'Unknown',
  };
  try {
    final info = await (deviceInfo ?? () => DeviceInfoPlugin().deviceInfo)()
        .timeout(timeout);
    if (info is IosDeviceInfo) {
      final model = info.modelName.isNotEmpty
          ? info.modelName
          : info.utsname.machine;
      return buildDeviceLabel(platform: 'iOS', model: model);
    }
    if (info is AndroidDeviceInfo) {
      return buildDeviceLabel(
        platform: 'Android',
        model: '${info.manufacturer} ${info.model}',
      );
    }
  } on Exception {
    // название устройства необязательно
  }
  return buildDeviceLabel(platform: fallback);
}
