import 'package:app/app/brand/face_id_icon.dart';
import 'package:app/features/auth/ui/pin_pad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Клавиша «Face ID» на экране кода.
final Finder faceIdKey = find.byType(FaceIdIcon);

/// Клавиша-цифра клавиатуры своего кода.
Finder digitKey(String digit) =>
    find.descendant(of: find.byType(PinPad), matching: find.text(digit));

/// Клавиша «Удалить».
final Finder deleteKey = find.byIcon(Icons.backspace_outlined);

/// Нажимает цифры [pin] по одной (каждая со своим кадром). Паузы после последней нет: ответ родителя приходит позже.
Future<void> tapPin(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    await tester.tap(digitKey(digit));
    await tester.pump();
  }
}

/// Сколько точек заполнено.
int filledDots(WidgetTester tester) => find
    .byWidgetPredicate(
      (w) =>
          w.key is ValueKey &&
          (w.key! as ValueKey).value.toString().startsWith('pin-dot-filled'),
    )
    .evaluate()
    .length;

/// Сколько точек пусто.
int emptyDots(WidgetTester tester) => find
    .byWidgetPredicate(
      (w) =>
          w.key is ValueKey &&
          (w.key! as ValueKey).value.toString().startsWith('pin-dot-empty'),
    )
    .evaluate()
    .length;
