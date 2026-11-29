import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'blank_check.dart';

/// Строка `BLANK …`, если PNG пустой (больше 99,9% пикселей выборки одного цвета), иначе null. Нечитаемый PNG пустым не считается
/// (его ловит сравнение).
String? blankLine(String name, Uint8List png) {
  final image = img.decodePng(png);
  if (image == null) return null;
  final rgba = image.getBytes(order: img.ChannelOrder.rgba);
  final dominant = dominantColor(rgba, image.width, image.height);
  if (!isBlankShare(dominant.share)) return null;
  return 'BLANK ${blankMessage(name, dominant.share, dominant.color)}';
}

/// Какие снимки сравниваются с эталонами: экран кода на трёх масштабах (`01_code_empty_*`) и экраны первого входа без данных и без
/// времени суток: «Придумайте код» (`10_create_pin_*`), «Повторите код» (`11_confirm_pin_*`) и «Включить Face ID?» (`12_faceid_offer_*`)
/// на обычном и максимальном шрифте (первый прогон слоя 1 — `a1.0`, второй — `cmax`). Экраны с данными (верх «Обзора» с датой и
/// «N дней просрочки», остаток, карточка) меняются ежедневно, а приветствие, клавиатура кода на нём, ошибка кода и пауза зависят
/// от времени суток, имени и часов (подпись «Подождите N с»): их снимки только для просмотра. Чат «ИИ» (этап 6): пустой экран
/// (`16_chat_empty_a1.0`) и экран с ответом на «Сколько на счетах?» (`17_chat_answer_a1.0`, только обычный шрифт первого прогона):
/// ответ идёт по фиксированному демо-датасету (остаток, дата последнего снимка, плашка «старше трёх дней»), дней просрочки в нём нет;
/// после `seeddemo --reset` с другим генератором этот эталон пересоздаётся (решение владельца принять эталон с данными). Ответ
/// «Кто мне должен» (`17a_*`) с днями просрочки и экран на масштабе 2.0 и максимуме только для просмотра. Всего эталонов [goldenCount].
final RegExp goldenNames = RegExp(
  r'^(01_code_empty_(a1\.0|b2\.0|cmax)|1[0-2]_(create_pin|confirm_pin|faceid_offer)_(a1\.0|cmax)|16_chat_empty_a1\.0|17_chat_answer_a1\.0)$',
);

/// Сколько эталонов ждёт принятие (`--update-goldens`): 3 экрана кода + 3 экрана первого входа × 2 прогона слоя 1 + 2 экрана чата
/// в первом прогоне. Это же число проверяет `run_all.sh` (`GOLDEN_COUNT`).
const int goldenCount = 11;

/// Пиксель считается другим, если какой-то канал отличается больше чем на это.
const int channelTolerance = 12;

/// Сравнение снимка [actual] с эталоном `[goldenDir]/[name].png`. В [report] уходит одна строка:
/// `OK`, `NEW` (эталона нет), `DIFF` (расхождение; рядом с [diffDir] кладутся expected, actual и diff) или `UPDATED`
/// (режим `update` записал снимок как эталон).
Future<void> compareGolden({
  required String name,
  required Uint8List actual,
  required String goldenDir,
  required String diffDir,
  required String mode,
  required double maxPercent,
  required void Function(String) report,
}) async {
  // Пустой снимок не сравнивается с эталоном (пустой с пустым не «совпадение») и не записывается как эталон.
  final blank = blankLine(name, actual);
  if (blank != null) {
    report(blank);
    return;
  }
  final baseline = File('$goldenDir/$name.png');
  if (mode == 'update') {
    await baseline.create(recursive: true);
    await baseline.writeAsBytes(actual);
    report('UPDATED $name');
    return;
  }
  if (!baseline.existsSync()) {
    report('NEW $name эталона нет');
    return;
  }
  final expectedBytes = await baseline.readAsBytes();
  final expected = img.decodePng(expectedBytes);
  final got = img.decodePng(actual);
  if (expected == null || got == null) {
    report('DIFF $name не удалось прочитать PNG');
    return;
  }
  if (expected.width != got.width || expected.height != got.height) {
    report(
      'DIFF $name размер ${got.width}x${got.height} вместо ${expected.width}x${expected.height}',
    );
    await _saveDiff(diffDir, name, expectedBytes, actual, null);
    return;
  }
  var different = 0;
  var minX = got.width, minY = got.height, maxX = -1, maxY = -1;
  final diff = img.Image(width: got.width, height: got.height);
  for (var y = 0; y < got.height; y++) {
    for (var x = 0; x < got.width; x++) {
      final a = expected.getPixel(x, y);
      final b = got.getPixel(x, y);
      final delta = [
        (a.r - b.r).abs(),
        (a.g - b.g).abs(),
        (a.b - b.b).abs(),
        (a.a - b.a).abs(),
      ].reduce((m, v) => v > m ? v : m);
      if (delta > channelTolerance) {
        different++;
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;
        diff.setPixelRgba(x, y, 255, 0, 0, 255);
      } else {
        diff.setPixelRgba(x, y, b.r.toInt(), b.g.toInt(), b.b.toInt(), 80);
      }
    }
  }
  final percent = different * 100.0 / (got.width * got.height);
  if (percent <= maxPercent) {
    report('OK $name отличий ${percent.toStringAsFixed(4)}%');
  } else {
    report(
      'DIFF $name отличается $different пикселей (${percent.toStringAsFixed(3)}% при допуске $maxPercent%), '
      'область x $minX..$maxX, y $minY..$maxY',
    );
    await _saveDiff(diffDir, name, expectedBytes, actual, img.encodePng(diff));
  }
}

Future<void> _saveDiff(
  String diffDir,
  String name,
  List<int> expected,
  List<int> actual,
  List<int>? diff,
) async {
  await Directory(diffDir).create(recursive: true);
  await File('$diffDir/${name}_expected.png').writeAsBytes(expected);
  await File('$diffDir/${name}_actual.png').writeAsBytes(actual);
  if (diff != null) await File('$diffDir/${name}_diff.png').writeAsBytes(diff);
}
