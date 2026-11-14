import 'package:app/features/overview/data/overview_models.dart';
import 'package:app/features/overview/ui/insight_target.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/overview_fixture.dart';

// Соответствие «правило флага → экран подробностей». Пути записаны здесь литералами (не константами роутера): решение владельца
// 2026-11-14, таблица «Обзор → подробности».

InsightCard flagCard(InsightRule rule) =>
    card(status: InsightStatus.flag, variant: InsightVariant.alert, rule: rule);

void main() {
  group('карточка с находкой ведёт по правилу', () {
    const table = {
      InsightRule.receivableOverdue: '/home/receivables',
      InsightRule.cashGap30d: '/home/payments',
      InsightRule.runway: '/home/balance',
      InsightRule.profitDecline: '/home/profit',
      InsightRule.categoryChange: '/home/expenses',
    };
    for (final entry in table.entries) {
      test('${entry.key.wire} → ${entry.value}', () {
        expect(insightDetailPath(flagCard(entry.key)), entry.value);
      });
    }

    test('все пять путей различны', () {
      expect(table.values.toSet().length, 5);
    });
  });

  group('без перехода', () {
    test('сезонное предупреждение (прогноз) и неизвестное правило', () {
      expect(insightDetailPath(flagCard(InsightRule.seasonalOutlook)), isNull);
      expect(insightDetailPath(flagCard(InsightRule.unknown)), isNull);
    });

    test('«Всё в порядке» не ведёт, что бы ни прислал сервер в rule', () {
      for (final rule in InsightRule.values) {
        expect(
          insightDetailPath(card(rule: rule)),
          isNull,
          reason: 'спокойная карточка, правило ${rule.wire}',
        );
      }
    });

    test('пустое состояние «данных ещё нет» не ведёт', () {
      for (final rule in InsightRule.values) {
        expect(
          insightDetailPath(
            card(
              status: InsightStatus.noData,
              variant: InsightVariant.info,
              rule: rule,
            ),
          ),
          isNull,
          reason: rule.wire,
        );
      }
    });

    test(
      '«Проверено не всё» (inconclusive) с правилом ведёт, а без правила нет',
      () {
        expect(
          insightDetailPath(
            card(
              status: InsightStatus.inconclusive,
              variant: InsightVariant.info,
              rule: InsightRule.runway,
            ),
          ),
          '/home/balance',
        );
        expect(
          insightDetailPath(
            card(
              status: InsightStatus.inconclusive,
              variant: InsightVariant.info,
            ),
          ),
          isNull,
        );
      },
    );

    test('тревога сервера при no_data с блоком «Также отмечено» не пустая и ведёт по правилу', () {
      final c = card(
        status: InsightStatus.noData,
        variant: InsightVariant.alert,
        rule: InsightRule.cashGap30d,
      );
      expect(c.showsAsEmpty, isFalse);
      expect(insightDetailPath(c), '/home/payments');
    });
  });
}
