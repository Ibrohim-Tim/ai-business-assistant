import 'package:app/app/theme.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/charts/ui/chart_cards.dart';
import 'package:app/features/charts/ui/charts_messages.dart';
import 'package:app/features/debts/ui/debts_messages.dart' show bucketLabel;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/roboto.dart';

const _keys = [
  '0_30',
  '31_60',
  '61_90',
  '91_180',
  '181_365',
  '365_plus',
  'no_date',
];

AgingChart chart(Map<String, int> amounts) => AgingChart(
  asOf: CalendarDate(2026, 9, 29),
  totalKopecks: amounts.values.fold(0, (a, b) => a + b),
  buckets: [
    for (final key in _keys)
      AgingBucket(
        key: key,
        amountKopecks: amounts[key] ?? 0,
        count: amounts[key] == null ? 0 : 1,
      ),
  ],
  overdueKopecks: 0,
  summaryText: 'Вам должны',
  speechText: 'Кто должен',
);

void main() {
  setUpAll(loadRoboto);

  test('карточка «Кто должен» называет корзины так же, как экран «Долги»', () {
    for (final key in _keys) {
      expect(agingBucketLabel(key), bucketLabel(key), reason: key);
      expect(ageBucketKeys, contains(key));
    }
    // старые корзины просрочки читаются как раньше
    expect(agingBucketLabel('overdue_1_30'), 'Просрочка до 30 дней');
    expect(agingBucketLabel('чужой ключ'), 'Прочее');
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'строки только непустых корзин, у каждой подпись, тема ${brightness.name}',
      (t) async {
        t.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(t.platformDispatcher.clearAllTestValues);
        await t.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(brightness),
            home: Scaffold(
              body: AgingCardBody(
                chart: chart({
                  '0_30': 100000,
                  '91_180': 300000,
                  '365_plus': 50000,
                }),
              ),
            ),
          ),
        );
        expect(find.text('0–30 дней'), findsOneWidget);
        expect(find.text('91–180 дней'), findsOneWidget);
        expect(find.text('Старше года'), findsOneWidget);
        expect(find.text('31–60 дней'), findsNothing);
        expect(find.text('Без даты'), findsNothing);
      },
    );
  }
}
