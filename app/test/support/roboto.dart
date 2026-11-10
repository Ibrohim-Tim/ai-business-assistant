import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';

/// Roboto из кэша Flutter SDK: шрифт по умолчанию в тестах (Ahem) даёт всем знакам одну ширину и не отличил бы широкий знак
/// от узкого. Нет шрифта — тест падает, а не пропускается.
Future<void> loadRoboto() async {
  Directory? dir;
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) dir = Directory('$root/bin/cache/artifacts/material_fonts');
  if (dir == null || !dir.existsSync()) {
    var up = File(Platform.resolvedExecutable).parent;
    for (var i = 0; i < 8 && (dir == null || !dir.existsSync()); i++) {
      dir = Directory('${up.path}/artifacts/material_fonts');
      if (!dir.existsSync()) {
        dir = Directory('${up.path}/bin/cache/artifacts/material_fonts');
      }
      up = up.parent;
    }
  }
  // Три начертания, которые использует тема (400, 500, 600–700): без жирного абзацы заголовков мерились бы по обычному
  // начертанию, а оно уже настоящего жирного, и «влезает» было бы оптимистичным.
  final loader = FontLoader('Roboto');
  for (final file in [
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
  ]) {
    final font = File('${dir!.path}/$file');
    if (!font.existsSync()) {
      fail(
        'не найден $file в кэше Flutter SDK (${dir.path}): тесты ширины текста без него бессмысленны',
      );
    }
    final bytes = font.readAsBytesSync();
    loader.addFont(
      Future.value(ByteData.sublistView(Uint8List.fromList(bytes))),
    );
  }
  await loader.load();
}
