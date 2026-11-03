import 'dart:async';

import 'package:app/core/device/device_label.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _OtherInfo extends BaseDeviceInfo {
  _OtherInfo() : super(const {});
}

IosDeviceInfo iosInfo({
  String name = 'iPhone Ивана Петрова',
  String modelName = 'iPhone 15 Pro',
  String machine = 'iPhone16,1',
}) {
  return IosDeviceInfo.fromMap({
    'name': name,
    'systemName': 'iOS',
    'systemVersion': '26.0',
    'model': 'iPhone',
    'modelName': modelName,
    'localizedModel': 'iPhone',
    'identifierForVendor': 'vendor',
    'freeDiskSize': 1,
    'totalDiskSize': 2,
    'isPhysicalDevice': true,
    'isiOSAppOnMac': false,
    'isiOSAppOnVision': false,
    'physicalRamSize': 1,
    'availableRamSize': 1,
    'utsname': {
      'sysname': 'Darwin',
      'nodename': name,
      'release': '1',
      'version': '1',
      'machine': machine,
    },
  });
}

AndroidDeviceInfo androidInfo({
  String name = 'Телефон Ивана',
  String manufacturer = 'Google',
  String model = 'Pixel 8',
}) {
  return AndroidDeviceInfo.setMockInitialValues(
    version: AndroidBuildVersion.setMockInitialValues(
      codename: 'REL',
      incremental: '1',
      previewSdkInt: 0,
      release: '15',
      sdkInt: 35,
    ),
    board: 'b',
    bootloader: 'b',
    brand: 'google',
    device: 'd',
    display: 'd',
    fingerprint: 'f',
    hardware: 'h',
    host: 'h',
    id: 'i',
    manufacturer: manufacturer,
    model: model,
    product: 'p',
    name: name,
    supported32BitAbis: const [],
    supported64BitAbis: const [],
    supportedAbis: const [],
    tags: 't',
    time: 0,
    type: 't',
    isPhysicalDevice: true,
    freeDiskSize: 1,
    totalDiskSize: 2,
    systemFeatures: const [],
    isLowRamDevice: false,
    physicalRamSize: 1,
    availableRamSize: 1,
  );
}

void main() {
  group('buildDeviceLabel', () {
    test('платформа и модель', () {
      expect(
        buildDeviceLabel(platform: 'iOS', model: 'iPhone 15 Pro'),
        'iOS · iPhone 15 Pro',
      );
    });

    test('без модели — только платформа', () {
      expect(buildDeviceLabel(platform: 'iOS'), 'iOS');
      expect(buildDeviceLabel(platform: 'iOS', model: ''), 'iOS');
      expect(buildDeviceLabel(platform: 'iOS', model: '  \n\t '), 'iOS');
    });

    test('не длиннее 64 символов', () {
      final label = buildDeviceLabel(platform: 'iOS', model: 'M' * 500);
      expect(label.runes.length, maxDeviceLabelLength);
      expect(label.startsWith('iOS · MMM'), isTrue);
    });

    test('граница: ровно 64 символа остаются, 65-й отрезается', () {
      final exact = 'x' * (maxDeviceLabelLength - 'iOS · '.length);
      expect(buildDeviceLabel(platform: 'iOS', model: exact).runes.length, 64);
      expect(
        buildDeviceLabel(platform: 'iOS', model: '${exact}y').runes.length,
        64,
      );
      expect(
        buildDeviceLabel(platform: 'iOS', model: '${exact}y').endsWith('y'),
        isFalse,
      );
    });

    test('длина считается в символах, а не в байтах или кодовых единицах', () {
      final label = buildDeviceLabel(platform: 'iOS', model: 'Я' * 100);
      expect(label.runes.length, 64);
      final emoji = buildDeviceLabel(platform: 'iOS', model: '😀' * 100);
      expect(emoji.runes.length, 64);
      expect(
        emoji.runes.every(
          (r) =>
              r == 0x1F600 ||
              r == 0x20 ||
              r == 0xB7 ||
              r == 0x69 ||
              r == 0x4F ||
              r == 0x53,
        ),
        isTrue,
      );
    });

    test('управляющие и невидимые знаки удаляются, пробелы схлопываются', () {
      final label = buildDeviceLabel(
        platform: 'iOS',
        model: 'iPhone\u0000\u200B\u202E  15\n\tPro\u00A0Max',
      );
      expect(label, 'iOS · iPhone 15 Pro Max');
    });

    test('невидимый знак между пробелами не оставляет двойного пробела', () {
      expect(
        buildDeviceLabel(platform: 'iOS', model: 'iPhone \u200B 15'),
        'iOS · iPhone 15',
      );
    });
  });

  group('readDeviceLabel', () {
    test('iOS: модель, а не имя, заданное пользователем', () async {
      final label = await readDeviceLabel(
        deviceInfo: () async => iosInfo(),
        platform: TargetPlatform.iOS,
      );
      expect(label, 'iOS · iPhone 15 Pro');
      expect(label, isNot(contains('Иван')));
      expect(label, isNot(contains('Петров')));
    });

    test('iOS без названия модели: идентификатор модели', () async {
      final label = await readDeviceLabel(
        deviceInfo: () async => iosInfo(modelName: '', machine: 'iPhone16,1'),
      );
      expect(label, 'iOS · iPhone16,1');
    });

    test('Android: производитель и модель, без имени', () async {
      final label = await readDeviceLabel(
        deviceInfo: () async => androidInfo(),
        platform: TargetPlatform.android,
      );
      expect(label, 'Android · Google Pixel 8');
      expect(label, isNot(contains('Иван')));
    });

    test('сбой чтения: только название платформы', () async {
      expect(
        await readDeviceLabel(
          deviceInfo: () async => throw Exception('нет данных'),
          platform: TargetPlatform.iOS,
        ),
        'iOS',
      );
      expect(
        await readDeviceLabel(
          deviceInfo: () async => throw Exception('x'),
          platform: TargetPlatform.android,
        ),
        'Android',
      );
    });

    test('неизвестный тип данных: только название платформы', () async {
      expect(
        await readDeviceLabel(
          deviceInfo: () async => _OtherInfo(),
          platform: TargetPlatform.iOS,
        ),
        'iOS',
      );
      expect(
        await readDeviceLabel(
          deviceInfo: () async => _OtherInfo(),
          platform: TargetPlatform.macOS,
        ),
        'Unknown',
      );
    });

    test(
      'источник данных не отвечает: через таймаут только название платформы',
      () async {
        final never = Completer<BaseDeviceInfo>();
        final label = await readDeviceLabel(
          deviceInfo: () => never.future,
          platform: TargetPlatform.iOS,
          timeout: const Duration(milliseconds: 30),
        );
        expect(label, 'iOS');
      },
    );

    test('результат всегда в пределах 64 символов', () async {
      final label = await readDeviceLabel(
        deviceInfo: () async => iosInfo(modelName: 'Z' * 200),
      );
      expect(label.runes.length, lessThanOrEqualTo(maxDeviceLabelLength));
    });
  });
}
