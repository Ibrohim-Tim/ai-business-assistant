import 'dart:async';

import 'package:flutter/foundation.dart';

/// Выполняет [body] и возвращает всё, что за это время попало в print и debugPrint.
Future<List<String>> captureOutput(Future<void> Function() body) async {
  final output = <String>[];
  final previous = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null) output.add(message);
  };
  try {
    await runZoned(
      body,
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => output.add(line),
      ),
    );
  } finally {
    debugPrint = previous;
  }
  return output;
}
