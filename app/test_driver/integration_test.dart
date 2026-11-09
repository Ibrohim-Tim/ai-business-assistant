import 'dart:io';
import 'dart:typed_data';

import 'package:integration_test/integration_test_driver_extended.dart';

import 'golden_compare.dart';

/// Драйвер `flutter drive`: складывает снимки экрана приложения в каталог SCREENS_DIR и (слой 4) сравнивает экран кода
/// на трёх масштабах с эталонами из GOLDEN_DIR (экраны с данными в эталоны не входят).
///
/// Переменные окружения:
///  - SCREENS_DIR: куда класть все снимки (обязательна);
///  - GOLDEN_MODE: `compare` (по умолчанию `off`), `update` (принять снимки как эталоны) или `off`;
///  - GOLDEN_DIR: каталог эталонов (integration_test/goldens); GOLDEN_REPORT: файл отчёта (строки OK/NEW/DIFF/UPDATED);
///  - GOLDEN_MAX_PERCENT: допустимая доля отличающихся пикселей, % (по умолчанию 0.02).
/// Снимки берутся только на экранах без введённого кода активации (проверяет сам тест).

Future<void> main() async {
  final dir = Platform.environment['SCREENS_DIR'];
  if (dir == null || dir.isEmpty) {
    stderr.writeln('SCREENS_DIR не задан: снимки некуда складывать');
    exit(2);
  }
  final mode = Platform.environment['GOLDEN_MODE'] ?? 'off';
  final goldenDir = Platform.environment['GOLDEN_DIR'];
  final reportPath = Platform.environment['GOLDEN_REPORT'];
  final maxPercent =
      double.tryParse(Platform.environment['GOLDEN_MAX_PERCENT'] ?? '') ?? 0.02;

  void report(String line) {
    if (reportPath == null || reportPath.isEmpty) return;
    File(reportPath).writeAsStringSync('$line\n', mode: FileMode.append);
  }

  await integrationDriver(
    onScreenshot:
        (String name, List<int> image, [Map<String, Object?>? args]) async {
          final file = File('$dir/$name.png');
          await file.create(recursive: true);
          await file.writeAsBytes(image);
          // Пустой снимок (приложение не рисовало кадры) — ошибка прогона с понятным сообщением; для эталонов он не годится.
          final blank = blankLine(name, Uint8List.fromList(image));
          if (blank != null) {
            report(blank);
            stderr.writeln(blank);
            return false;
          }
          if (mode != 'off' &&
              goldenDir != null &&
              goldenNames.hasMatch(name)) {
            await compareGolden(
              name: name,
              actual: Uint8List.fromList(image),
              goldenDir: goldenDir,
              diffDir: '$dir/_golden_diff',
              mode: mode,
              maxPercent: maxPercent,
              report: report,
            );
          }
          return true;
        },
  );
}
