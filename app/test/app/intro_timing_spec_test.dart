import 'package:app/app/brand/brand_motion.dart';
import 'package:app/features/auth/ui/intro/intro_painter.dart';
import 'package:flutter_test/flutter_test.dart';

// Тайминги задания 8Б, записанные числами отдельно от кода (тест, берущий значения из констант, не заметил бы изменения константы):
// эффект успеха, ожидание данных, кольца Face ID.

void main() {
  test('эффект успеха: вспышка 700 мс, пауза 750 мс, выдержка первого приветствия 1600 мс', () {
    expect(successGlowDuration.inMilliseconds, 700);
    expect(successPause.inMilliseconds, 750);
    expect(firstGreetingHold.inMilliseconds, 1600);
    expect(successDotStep.inMilliseconds, 70);
    expect(successKeyStep.inMilliseconds, 25);
    expect(successKeyDuration.inMilliseconds, 400);
    expect(keyWaveStep.inMilliseconds, 35);
    expect(keyWaveDuration.inMilliseconds, 500);
    expect(glowSuccessGain, 1.7);
  });

  test('ожидание данных «Обзора» не дольше 1200 мс', () {
    expect(introDataWaitMax.inMilliseconds, 1200);
  });

  test('кольца Face ID: точка 78 pt от верха, 1100 мс, второе на 220 мс позже, масштаб 8', () {
    expect(successRingTop, 78);
    expect(successRingDuration.inMilliseconds, 1100);
    expect(successRingStagger.inMilliseconds, 220);
    expect(successRingScaleEnd, 8);
    // до старта и после конца колец нет
    expect(faceRingAt(0, 0), isNull);
    expect(faceRingAt(0, 1100), isNull);
    expect(faceRingAt(1, 219), isNull);
    expect(faceRingAt(1, 220), isNull);
    expect(faceRingAt(1, 221), isNotNull);
    expect(faceRingAt(1, 220 + 1100), isNull);
    // радиус растёт от базового к базовому × 8, прозрачность падает от 0,7
    final start = faceRingAt(0, 1)!;
    expect(start.radius, closeTo(14, 0.5));
    expect(start.alpha, closeTo(0.7, 0.01));
    final late = faceRingAt(0, 1099)!;
    expect(late.radius, closeTo(14 * 8, 0.5));
    expect(late.alpha, closeTo(0, 0.01));
    final mid = faceRingAt(0, 550)!;
    expect(mid.radius, inExclusiveRange(14, 14 * 8));
    expect(mid.alpha, closeTo(0.35, 0.01));
    // второе кольцо отстаёт: на одном и том же времени оно меньше первого
    expect(faceRingAt(1, 700)!.radius, lessThan(faceRingAt(0, 700)!.radius));
  });
}
