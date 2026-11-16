import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:app/features/charts/ui/chart_cards.dart';
import 'package:app/features/charts/ui/chart_colors.dart';
import 'package:app/features/charts/ui/charts_messages.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/charts_fixture.dart';

// Тексты раздела: слова макета не меняются, каждая фраза вне макета перечислена здесь и собрана из слов макета или из
// фактов. Строки под графиками и озвучка приходят с сервера и в приложении не пишутся.

const String nb = ' ';

/// Строки легенды в светлой палитре.
List<({String name, int amount, Color color})> _legendRows(
  ExpensesChart chart, {
  int limit = 4,
}) => expenseLegendRows(chart, palette: ChartPalette.light, limit: limit);

void main() {
  test('слова макета 1 и 5', () {
    expect(chartsTitle, 'Графики');
    expect(balanceCardTitle, 'Деньги на счёте');
    expect(incomeExpensesCardTitle, 'Доходы и расходы по месяцам');
    expect(profitCardTitle, 'Прибыль');
    expect(expensesCardTitle, 'Расходы по статьям');
    expect(receivablesCardTitle, 'Кто должен');
    expect(paymentsCardTitle, 'Платежи на 30 дней');
    expect(incomeLegend, 'Доходы');
    expect(expenseLegend, 'Расходы');
    expect(monthsChoiceLabel(3), '3 мес');
    expect(monthsChoiceLabel(6), '6 мес');
    expect(monthsChoiceLabel(12), '12 мес');
    expect(
      unknownAmountNote,
      'Пунктир с вопросом: срок есть, сумма пока неизвестна.',
    );
    expect(
      paymentsUnitText('тыс.$nb₽'),
      'тыс.$nb₽ по неделям, неделя считается с указанной даты',
    );
  });

  test('фразы вне макета: именно эти', () {
    expect(partialMonthNote, 'Неполный месяц показан контуром.');
    expect(loadingLabel, 'Загрузка');
    expect(noDataValue, 'Нет данных');
    expect(otherCategoriesName, 'Остальные статьи');
    expect(partialSuffix, ' (неполный)');
    expect(weekUnknownAmount, 'Есть срок без известной суммы.');
  });

  test('«Данные на 29 сентября 2026»', () {
    expect(
      chartsAsOfText(CalendarDate(2026, 9, 29)),
      'Данные на 29$nbсентября${nb}2026',
    );
    expect(
      chartsAsOfText(CalendarDate(2026, 1, 1)),
      'Данные на 1$nbянваря${nb}2026',
    );
  });

  test('строка единиц столбцов: «млн ₽, Апр — Сен», при одной подписи — только единица', () {
    expect(unitRangeText('млн$nb₽', 'Апр', 'Сен'), 'млн$nb₽, Апр — Сен');
    expect(unitRangeText('млн$nb₽', 'Сен', 'Сен'), 'млн$nb₽');
  });

  test(
    'подпись недели оси: «29.09», «6.10» (день без нуля, месяц с нулём)',
    () {
      expect(weekAxisLabel(CalendarDate(2026, 9, 29)), '29.09');
      expect(weekAxisLabel(CalendarDate(2026, 10, 6)), '6.10');
      expect(weekAxisLabel(CalendarDate(2026, 11, 3)), '3.11');
      expect(weekAxisLabel(CalendarDate(2026, 1, 5)), '5.01');
    },
  );

  test('название корзины по ключу сервера; незнакомый ключ — «Прочее»', () {
    expect(
      {
        for (final k in [
          'current',
          'overdue_1_30',
          'overdue_31_60',
          'overdue_60_plus',
          'no_due_date',
          'unknown',
          'новая',
        ])
          k: agingBucketLabel(k),
      },
      {
        'current': 'Не просрочено',
        'overdue_1_30': 'Просрочка до 30 дней',
        'overdue_31_60': 'Просрочка от 31 до 60 дней',
        'overdue_60_plus': 'Просрочка больше 60 дней',
        'no_due_date': 'Срок не указан',
        'unknown': 'Возраст не определён',
        'новая': 'Прочее',
      },
    );
  });

  test('месяц с годом в именительном падеже по ключу', () {
    expect(monthYearText('2026-09'), 'сентябрь 2026');
    expect(monthYearText('2025-01'), 'январь 2025');
    expect(monthYearText('2026-12'), 'декабрь 2026');
    expect(monthNominative(1), 'январь');
    expect(monthNominative(12), 'декабрь');
  });

  group('легенда статей расходов: первые четыре и «Остальные статьи»', () {
    ExpenseItem item(String name, int amount, {bool other = false}) =>
        ExpenseItem(
          category: name,
          other: other,
          count: 1,
          amountKopecks: amount,
          shareBps: 0,
          previousAmountKopecks: 0,
          changeKopecks: 0,
          changeBps: null,
        );
    ExpensesChart chart(List<ExpenseItem> items) => ExpensesChart(
      asOf: chartsAsOf,
      period: null,
      dataFrom: null,
      totalKopecks: 0,
      items: items,
      summaryText: 's',
      speechText: 'v',
    );

    test('пять статей и свёртка: четыре названия, остальное одной строкой с суммой', () {
      final rows = _legendRows(sampleExpenses());
      expect(
        [for (final r in rows) r.name],
        [
          'Зарплата',
          'Материалы',
          'Аренда',
          'Транспорт и логистика',
          'Остальные статьи',
        ],
      );
      expect(rows.last.amount, 12000000 + 4158600);
      expect(rows.first.amount, 108000000);
    });
    test('четыре статьи без свёртки — без строки «Остальные статьи»', () {
      final rows = _legendRows(
        chart([item('А', 4), item('Б', 3), item('В', 2), item('Г', 1)]),
      );
      expect(rows.length, 4);
      expect(rows.map((r) => r.name), ['А', 'Б', 'В', 'Г']);
    });
    test('пять статей: пятая сворачивается в «Остальные статьи»', () {
      final rows = _legendRows(
        chart([
          item('А', 5),
          item('Б', 4),
          item('В', 3),
          item('Г', 2),
          item('Д', 1),
        ]),
      );
      expect(rows.length, 5);
      expect(rows.last.name, 'Остальные статьи');
      expect(rows.last.amount, 1);
    });
    test('свёртка сервера складывается с пятой статьёй и дальше', () {
      final rows = _legendRows(
        chart([
          item('А', 5),
          item('Б', 4),
          item('В', 3),
          item('Г', 2),
          item('Д', 10),
          item('Остальные статьи', 7, other: true),
        ]),
      );
      expect(rows.last.amount, 10 + 7);
    });
    test('свёртка сервера среди первых статей уходит в «Остальные статьи», следующие остаются своими строками', () {
      final rows = _legendRows(
        chart([
          item('А', 5),
          item('Прочее сервера', 4, other: true),
          item('В', 3),
        ]),
      );
      expect([for (final r in rows) r.name], ['А', 'В', 'Остальные статьи']);
      expect(rows.last.amount, 4);
      expect(rows.last.color, ChartColors.otherCategory);
    });
    test('нулевые и отрицательные статьи в легенде не показываются', () {
      final rows = _legendRows(
        chart([item('А', 5), item('Б', 0), item('В', -3)]),
      );
      expect(rows.map((r) => r.name), ['А']);
    });
    test('другой предел показывает больше названий', () {
      final rows = _legendRows(
        chart([
          item('А', 5),
          item('Б', 4),
          item('В', 3),
          item('Г', 2),
          item('Д', 1),
        ]),
        limit: 5,
      );
      expect(rows.length, 5);
      expect(rows.last.name, 'Д');
    });
    test('цвета легенды по порядку статей, у свёртки серый', () {
      final rows = _legendRows(sampleExpenses());
      expect(rows[0].color == rows[1].color, isFalse);
      expect(rows.last.color.toARGB32(), 0xFFD9D6CA);
    });
  });

  group('детали (макеты 2–5): фразы вне макета и чистые функции', () {
    test('фразы: именно эти', () {
      expect(backToChartsLabel, 'Назад к графикам');
      expect(openDetailHint, 'Открыть подробности');
      expect(balanceChartTitle, 'Остаток на конец месяца');
      expect(valuesByMonthTitle, 'Значения по месяцам');
      expect(expensesTotalLabel, 'Всего');
      expect(expensesCategoriesTitle, 'Статьи расходов');
      expect(expensesPreviousLabel, 'Прошлый период');
      expect(expensesWasLabel, 'Было');
      expect(expensesChangeLabel, 'Изменение');
      expect(expensesShareLabel, 'Доля');
      expect(expensesComparisonTitle, 'Сравнение');
      expect(expensesOtherCount(3), 'Статей: 3');
      expect(receivablesTotalLabel, 'Всего должны');
      expect(receivablesByAgeTitle, 'По возрасту долга');
      expect(receivablesOverdueLabel, 'Просрочено всего');
      expect(paymentsKnownLabel, 'Известные платежи');
      expect(paymentsByWeekTitle, 'По неделям');
      expect(paymentsSeparateTitle, 'Не входит в столбцы');
      expect(paymentsOverdueLabel, 'Просрочено');
      expect(paymentsUndatedLabel, 'Без срока');
      expect(paymentsUnknownCountLabel, 'Срок без суммы');
      expect(countText(2), '2 шт.');
    });

    test('в словах деталей нет прогнозов и оценок', () {
      final all = [
        backToChartsLabel,
        openDetailHint,
        balanceChartTitle,
        valuesByMonthTitle,
        expensesTotalLabel,
        expensesCategoriesTitle,
        expensesPreviousLabel,
        expensesWasLabel,
        expensesChangeLabel,
        expensesShareLabel,
        expensesComparisonTitle,
        receivablesTotalLabel,
        receivablesByAgeTitle,
        receivablesOverdueLabel,
        paymentsKnownLabel,
        paymentsByWeekTitle,
        paymentsSeparateTitle,
        paymentsOverdueLabel,
        paymentsUndatedLabel,
        paymentsUnknownCountLabel,
      ].join(' ').toLowerCase();
      for (final word in [
        'прогноз',
        'скачок',
        'вырос',
        'снизил',
        'рекоменд',
        'риск',
        'хорош',
        'плох',
      ]) {
        expect(all.contains(word), isFalse, reason: word);
      }
    });

    test('previousMonthKey: обычный месяц, январь, граница года', () {
      expect(previousMonthKey('2026-09'), '2026-08');
      expect(previousMonthKey('2026-02'), '2026-01');
      expect(previousMonthKey('2026-01'), '2025-12');
      expect(previousMonthKey('2026-12'), '2026-11');
      expect(previousMonthKey('2026-10'), '2026-09');
    });

    test(
      'подпись выбора месяца: заглавная буква, у неполного месяца границы дней',
      () {
        expect(expensesMonthChoiceLabel('2026-08'), 'Август 2026');
        expect(
          expensesMonthChoiceLabel(
            '2026-09',
            from: CalendarDate(2026, 9, 1),
            to: CalendarDate(2026, 9, 29),
            partial: true,
          ),
          'Сентябрь 2026, 1–29',
        );
        // полный месяц границ не показывает, даже если они переданы
        expect(
          expensesMonthChoiceLabel(
            '2026-08',
            from: CalendarDate(2026, 8, 1),
            to: CalendarDate(2026, 8, 31),
          ),
          'Август 2026',
        );
        // неполный без границ: только месяц
        expect(
          expensesMonthChoiceLabel('2026-09', partial: true),
          'Сентябрь 2026',
        );
      },
    );

    test('окно платежей: даты как в подзаголовке макета, но из ответа', () {
      expect(
        paymentsWindowText(
          CalendarDate(2026, 9, 29),
          CalendarDate(2026, 10, 29),
        ),
        'С 29$nbсентября${nb}2026 по 29$nbоктября${nb}2026',
      );
    });
  });
}
