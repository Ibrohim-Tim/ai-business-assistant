import 'package:app/core/storage/settings_store.dart';
import 'package:app/features/settings/domain/text_scale.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

double scaled(double system, TextSizeChoice c) =>
    composeTextScaler(TextScaler.linear(system), c).scale(100) / 100;

void main() {
  test('«как в системе» возвращает системный масштаб без изменений', () {
    for (final s in [0.8, 1.0, 2.0, 3.1176, 4.0]) {
      expect(scaled(s, TextSizeChoice.system), closeTo(s, 1e-9));
    }
  });

  test('«крупнее» ×1,15, «максимальный» ×1,3 от системного', () {
    expect(scaled(1.0, TextSizeChoice.larger), closeTo(1.15, 1e-9));
    expect(scaled(1.0, TextSizeChoice.largest), closeTo(1.3, 1e-9));
    expect(scaled(2.0, TextSizeChoice.larger), closeTo(2.3, 1e-9));
    expect(scaled(2.0, TextSizeChoice.largest), closeTo(2.6, 1e-9));
  });

  test('итог не больше максимума iOS 3,1176', () {
    expect(
      scaled(3.1176, TextSizeChoice.larger),
      closeTo(maxAppTextScale, 1e-9),
    );
    expect(
      scaled(3.1176, TextSizeChoice.largest),
      closeTo(maxAppTextScale, 1e-9),
    );
    expect(scaled(2.8, TextSizeChoice.largest), closeTo(maxAppTextScale, 1e-9));
  });

  test(
    'выбор не уменьшает системный масштаб, даже если он уже выше предела',
    () {
      expect(scaled(3.5, TextSizeChoice.larger), closeTo(3.5, 1e-9));
      expect(scaled(3.5, TextSizeChoice.largest), closeTo(3.5, 1e-9));
    },
  );

  test('нелинейный системный масштаб заменяется линейным по размеру 100', () {
    final r = composeTextScaler(
      TextScaler.linear(1.0).clamp(maxScaleFactor: 1.0),
      TextSizeChoice.larger,
    );
    expect(r.scale(14), closeTo(14 * 1.15, 1e-9));
  });
}
