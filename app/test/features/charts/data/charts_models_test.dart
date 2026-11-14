import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/charts/data/charts_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/charts_json.dart';

// Разбор ответов `GET /v1/charts/series`: образцы в форме бэкенда (charts_json.dart), строгий разбор — любое расхождение с
// контрактом даёт ApiBadResponse.

Matcher get bad => throwsA(isA<ApiBadResponse>());

Map<String, Object?> without(Map<String, Object?> m, String key) =>
    Map.of(m)..remove(key);

Map<String, Object?> with_(Map<String, Object?> m, String key, Object? v) =>
    Map.of(m)..[key] = v;

void main() {
  group('balance', () {
    test('образец сервера: точки, остаток, даты, период', () {
      final c = BalanceChart.fromJson(balanceJson());
      expect(c.asOf, CalendarDate(2026, 9, 29));
      expect(c.dataFrom, CalendarDate(2024, 12, 1));
      expect(c.balanceKopecks, 152948200);
      expect(c.period!.key, '2026-09');
      expect(c.period!.partial, isTrue);
      expect(c.period!.from, CalendarDate(2026, 9, 1));
      expect(c.period!.to, CalendarDate(2026, 9, 29));
      expect(c.points.length, 3);
      expect(c.points.last.label, 'Сен');
      expect(c.points.last.partial, isTrue);
      expect(c.points.last.date, CalendarDate(2026, 9, 29));
      expect(c.points.first.valueKopecks, 162802000);
      expect(c.hasValues, isTrue);
      expect(c.summaryText, contains('1 529 482'));
      expect(c.speechText, startsWith('Деньги на счёте.'));
    });

    test(
      'нет данных: as_of, остаток и период null, точек нет, текст сервера',
      () {
        final c = BalanceChart.fromJson(noDataBalanceJson());
        expect(c.asOf, isNull);
        expect(c.period, isNull);
        expect(c.balanceKopecks, isNull);
        expect(c.points, isEmpty);
        expect(c.hasValues, isFalse);
        expect(c.summaryText, 'Данных ещё нет, синхронизация не прошла.');
      },
    );

    test('точка без значения: значение и дата null вместе (месяц до первого снимка)', () {
      final j = balanceJson();
      (j['points']! as List).insert(
        0,
        balancePointJson('2026-06', 'Июн', null),
      );
      final c = BalanceChart.fromJson(j);
      expect(c.points.first.valueKopecks, isNull);
      expect(c.points.first.date, isNull);
      expect(c.hasValues, isTrue);
    });

    test('все точки без значений: hasValues ложно (нечего рисовать)', () {
      final j = with_(balanceJson(), 'points', [
        balancePointJson('2026-08', 'Авг', null),
        balancePointJson('2026-09', 'Сен', null),
      ]);
      expect(BalanceChart.fromJson(j).hasValues, isFalse);
    });

    test('значение без даты или дата без значения — нарушение контракта', () {
      final noDate = balancePointJson('2026-09', 'Сен', 5)..['date'] = null;
      expect(
        () => BalanceChart.fromJson(with_(balanceJson(), 'points', [noDate])),
        bad,
      );
      final noValue = balancePointJson('2026-09', 'Сен', 5)
        ..['value_kopecks'] = null;
      expect(
        () => BalanceChart.fromJson(with_(balanceJson(), 'points', [noValue])),
        bad,
      );
    });

    for (final key in [
      'metric',
      'as_of',
      'period',
      'balance_kopecks',
      'data_from',
      'points',
      'summary_text',
      'speech_text',
    ]) {
      test('нет ключа $key — ApiBadResponse', () {
        expect(() => BalanceChart.fromJson(without(balanceJson(), key)), bad);
      });
    }

    test('чужая метрика, битая дата, не-число, пустой или нестроковый текст — ApiBadResponse', () {
      expect(
        () => BalanceChart.fromJson(with_(balanceJson(), 'metric', 'cashflow')),
        bad,
      );
      expect(
        () =>
            BalanceChart.fromJson(with_(balanceJson(), 'as_of', '2026-02-30')),
        bad,
      );
      expect(
        () => BalanceChart.fromJson(with_(balanceJson(), 'as_of', 20260929)),
        bad,
      );
      expect(
        () =>
            BalanceChart.fromJson(with_(balanceJson(), 'balance_kopecks', '5')),
        bad,
      );
      expect(
        () =>
            BalanceChart.fromJson(with_(balanceJson(), 'balance_kopecks', 1.5)),
        bad,
      );
      expect(
        () => BalanceChart.fromJson(with_(balanceJson(), 'summary_text', '  ')),
        bad,
      );
      expect(
        () => BalanceChart.fromJson(with_(balanceJson(), 'speech_text', 5)),
        bad,
      );
      expect(
        () => BalanceChart.fromJson(with_(balanceJson(), 'points', 'нет')),
        bad,
      );
      expect(
        () => BalanceChart.fromJson(with_(balanceJson(), 'points', [5])),
        bad,
      );
    });

    test('месяца 13 и 00 в ключе точки и периода не бывает', () {
      for (final key in ['2026-13', '2026-00']) {
        final p = balancePointJson(key, 'Мес', 100, date: '2026-09-28');
        expect(
          () => BalanceChart.fromJson(with_(balanceJson(), 'points', [p])),
          bad,
          reason: 'точка $key',
        );
        final period = {...periodJson(), 'key': key};
        expect(
          () => BalanceChart.fromJson(with_(balanceJson(), 'period', period)),
          bad,
          reason: 'период $key',
        );
      }
      final december = balancePointJson(
        '2026-12',
        'Дек',
        100,
        date: '2026-12-28',
      );
      expect(
        BalanceChart.fromJson(with_(balanceJson(), 'points', [december]))
            .points
            .single
            .key,
        '2026-12',
      );
    });

    test(
      'ключ точки не «ГГГГ-ММ», метка пуста, partial не bool — ApiBadResponse',
      () {
        for (final broken in [
          balancePointJson('2026-13', 'Сен', 5)..['key'] = '2026-13',
          balancePointJson('2026-9', 'Сен', 5)..['key'] = '2026-9',
          balancePointJson('2026-09', '', 5),
          balancePointJson('2026-09', 'Сен', 5)..['partial'] = 'да',
        ]) {
          expect(
            () =>
                BalanceChart.fromJson(with_(balanceJson(), 'points', [broken])),
            bad,
          );
        }
      },
    );

    test(
      'период: нет границы, partial не bool, не объект — ApiBadResponse',
      () {
        expect(
          () =>
              BalanceChart.fromJson(with_(balanceJson(), 'period', 'сентябрь')),
          bad,
        );
        expect(
          () => BalanceChart.fromJson(
            with_(balanceJson(), 'period', without(periodJson(), 'to')),
          ),
          bad,
        );
        expect(
          () => BalanceChart.fromJson(
            with_(balanceJson(), 'period', with_(periodJson(), 'partial', 1)),
          ),
          bad,
        );
      },
    );
  });

  group('cashflow', () {
    test('образец сервера', () {
      final c = CashflowChart.fromJson(cashflowJson());
      expect(c.points.length, 3);
      final aug = c.points[1];
      expect(aug.incomeKopecks, 250200000);
      expect(aug.expenseKopecks, 215895200);
      expect(aug.profitKopecks, 34304800);
      expect(c.points.last.partial, isTrue);
      expect(c.hasValues, isTrue);
    });

    test(
      'месяц до первого снимка: три суммы null; все такие — нечего рисовать',
      () {
        final j = with_(cashflowJson(), 'points', [
          cashflowPointJson('2026-08', 'Авг', null, null),
        ]);
        final c = CashflowChart.fromJson(j);
        expect(c.points.single.incomeKopecks, isNull);
        expect(c.points.single.hasValues, isFalse);
        expect(c.hasValues, isFalse);
      },
    );

    test('три суммы либо все есть, либо все null', () {
      for (final key in [
        'income_kopecks',
        'expense_kopecks',
        'profit_kopecks',
      ]) {
        final p = cashflowPointJson('2026-09', 'Сен', 100, 40)..[key] = null;
        expect(
          () => CashflowChart.fromJson(with_(cashflowJson(), 'points', [p])),
          bad,
          reason: key,
        );
      }
    });

    test('прибыль есть, а доходов и расходов нет — нарушение контракта', () {
      final p = cashflowPointJson('2026-09', 'Сен', null, null)
        ..['profit_kopecks'] = 123;
      expect(
        () => CashflowChart.fromJson(with_(cashflowJson(), 'points', [p])),
        bad,
      );
    });

    test('прибыль не равна доходам минус расходам — нарушение контракта', () {
      final p = cashflowPointJson('2026-09', 'Сен', 100, 40)
        ..['profit_kopecks'] = 61;
      expect(
        () => CashflowChart.fromJson(with_(cashflowJson(), 'points', [p])),
        bad,
      );
    });

    test('убыток — отрицательная прибыль, это число, а не «нет данных»', () {
      final p = cashflowPointJson('2026-01', 'Янв', 100, 300);
      final c = CashflowChart.fromJson(with_(cashflowJson(), 'points', [p]));
      expect(c.points.single.profitKopecks, -200);
      expect(c.points.single.hasValues, isTrue);
    });

    test('чужая метрика и нет ключа — ApiBadResponse', () {
      expect(
        () =>
            CashflowChart.fromJson(with_(cashflowJson(), 'metric', 'balance')),
        bad,
      );
      for (final key in [
        'as_of',
        'period',
        'data_from',
        'points',
        'summary_text',
      ]) {
        expect(
          () => CashflowChart.fromJson(without(cashflowJson(), key)),
          bad,
          reason: key,
        );
      }
    });
  });

  group('expenses_by_category: previous (сравнение с прошлым периодом)', () {
    test('образец: период, итог, разница и процент', () {
      final c = ExpensesChart.fromJson(expensesJson());
      final p = c.previous!;
      expect(p.period.key, '2026-08');
      expect(p.period.from, CalendarDate(2026, 8, 1));
      expect(p.period.to, CalendarDate(2026, 8, 29));
      expect(p.period.partial, isTrue);
      expect(p.totalKopecks, 200000000);
      expect(p.changeKopecks, 24158600);
      expect(p.changeBps, 1208);
    });

    test(
      'previous: null допустим (as_of неизвестен), change_bps: null допустим',
      () {
        expect(
          ExpensesChart.fromJson(with_(expensesJson(), 'previous', null))
              .previous,
          isNull,
        );
        final prev = {...(expensesJson()['previous']! as Map<String, Object?>)}
          ..['change_bps'] = null;
        expect(
          ExpensesChart.fromJson(with_(expensesJson(), 'previous', prev))
              .previous!
              .changeBps,
          isNull,
        );
      },
    );

    test('нарушения контракта — ApiBadResponse', () {
      final good = expensesJson()['previous']! as Map<String, Object?>;
      expect(
        () => ExpensesChart.fromJson(without(expensesJson(), 'previous')),
        throwsA(isA<ApiBadResponse>()),
      );
      expect(
        () => ExpensesChart.fromJson(with_(expensesJson(), 'previous', 'x')),
        throwsA(isA<ApiBadResponse>()),
      );
      for (final key in [
        'period',
        'total_kopecks',
        'change_kopecks',
        'change_bps',
      ]) {
        expect(
          () => ExpensesChart.fromJson(
            with_(expensesJson(), 'previous', without(good, key)),
          ),
          throwsA(isA<ApiBadResponse>()),
          reason: key,
        );
      }
      expect(
        () => ExpensesChart.fromJson(
          with_(expensesJson(), 'previous', with_(good, 'total_kopecks', '5')),
        ),
        throwsA(isA<ApiBadResponse>()),
      );
      expect(
        () => ExpensesChart.fromJson(
          with_(expensesJson(), 'previous', with_(good, 'period', null)),
        ),
        throwsA(isA<ApiBadResponse>()),
      );
    });
  });

  group('expenses_by_category', () {
    test(
      'образец сервера: статьи, свёртка, изменение в процентах может быть null',
      () {
        final c = ExpensesChart.fromJson(expensesJson());
        expect(c.totalKopecks, 224158600);
        expect(c.items.length, 2);
        expect(c.items.first.category, 'Зарплата');
        expect(c.items.first.other, isFalse);
        expect(c.items.first.changeBps, 0);
        expect(c.items.last.other, isTrue);
        expect(c.items.last.count, 2);
        expect(c.items.last.changeBps, isNull);
        expect(c.hasValues, isTrue);
      },
    );

    test(
      'нет расходов: пусто; нули и отрицательный итог — нечего рисовать',
      () {
        final empty = with_(
          with_(expensesJson(), 'items', <Object>[]),
          'total_kopecks',
          0,
        );
        expect(ExpensesChart.fromJson(empty).hasValues, isFalse);
        final refund = with_(expensesJson(), 'items', [
          {
            ...(expensesJson()['items']! as List).first as Map<String, Object?>,
            'amount_kopecks': -500,
          },
        ]);
        expect(ExpensesChart.fromJson(refund).hasValues, isFalse);
        final zeroItem = with_(expensesJson(), 'items', [
          {
            ...(expensesJson()['items']! as List).first as Map<String, Object?>,
            'amount_kopecks': 0,
          },
        ]);
        expect(ExpensesChart.fromJson(zeroItem).hasValues, isFalse);
      },
    );

    test('без данных: total_kopecks и period null', () {
      final j = {
        ...expensesJson(),
        'as_of': null,
        'period': null,
        'total_kopecks': null,
        'items': <Object>[],
      };
      final c = ExpensesChart.fromJson(j);
      expect(c.totalKopecks, isNull);
      expect(c.period, isNull);
      expect(c.hasValues, isFalse);
    });

    test('статья: нет ключа, count отрицателен, не-число — ApiBadResponse', () {
      Map<String, Object?> item() => Map.of(
        (expensesJson()['items']! as List).first as Map<String, Object?>,
      );
      for (final key in [
        'category',
        'other',
        'count',
        'amount_kopecks',
        'share_bps',
        'previous_amount_kopecks',
        'change_kopecks',
        'change_bps',
      ]) {
        expect(
          () => ExpensesChart.fromJson(
            with_(expensesJson(), 'items', [without(item(), key)]),
          ),
          bad,
          reason: key,
        );
      }
      expect(
        () => ExpensesChart.fromJson(
          with_(expensesJson(), 'items', [item()..['count'] = -1]),
        ),
        bad,
      );
      expect(
        () => ExpensesChart.fromJson(
          with_(expensesJson(), 'items', [item()..['amount_kopecks'] = '5']),
        ),
        bad,
      );
    });
  });

  group('receivables_aging', () {
    test('образец сервера: шесть корзин, итог, просрочка', () {
      final c = AgingChart.fromJson(agingJson());
      expect(c.totalKopecks, 180000000);
      expect(c.buckets.map((b) => b.key), [
        'current',
        'overdue_1_30',
        'overdue_31_60',
        'overdue_60_plus',
        'no_due_date',
        'unknown',
      ]);
      expect(c.buckets.first.amountKopecks, 88000000);
      expect(c.buckets.first.count, 2);
      expect(c.overdueKopecks, 92000000);
      expect(c.hasValues, isTrue);
    });

    test('без снимков: просрочка null; долгов нет — нечего рисовать', () {
      final j = {
        ...agingJson(),
        'as_of': null,
        'overdue_kopecks': null,
        'total_kopecks': 0,
      };
      (j['buckets']! as List).clear();
      final c = AgingChart.fromJson(j);
      expect(c.overdueKopecks, isNull);
      expect(c.asOf, isNull);
      expect(c.hasValues, isFalse);
    });

    test('корзина: нет суммы или числа — ApiBadResponse', () {
      expect(
        () => AgingChart.fromJson(
          with_(agingJson(), 'buckets', [
            {'key': 'current', 'count': 1},
          ]),
        ),
        bad,
      );
      expect(
        () => AgingChart.fromJson(
          with_(agingJson(), 'buckets', [
            {'key': 'current', 'amount_kopecks': 1},
          ]),
        ),
        bad,
      );
      expect(
        () => AgingChart.fromJson(with_(agingJson(), 'total_kopecks', null)),
        bad,
      );
    });
  });

  group('payments_30d', () {
    test('образец сервера: пять недель, окно, сроки без суммы', () {
      final c = PaymentsChart.fromJson(paymentsJson());
      expect(c.weeks.length, 5);
      expect(c.weeks.first.from, CalendarDate(2026, 9, 29));
      expect(c.weeks.first.days, 7);
      expect(c.weeks.last.days, 3);
      expect(c.weeks[3].unknownAmountCount, 1);
      expect(c.windowFrom, CalendarDate(2026, 9, 29));
      expect(c.windowTo, CalendarDate(2026, 10, 29));
      expect(c.totalKopecks, 114900000);
      expect(c.overdueKopecks, 0);
      expect(c.hasValues, isTrue);
    });

    test('нет платежей и сроков без суммы — нечего рисовать; срок без суммы — есть что рисовать', () {
      final zero = {
        ...paymentsJson(),
        'weeks': [weekJson('2026-09-29', '2026-10-05', 7, 0, 0)],
      };
      expect(PaymentsChart.fromJson(zero).hasValues, isFalse);
      final unknown = {
        ...paymentsJson(),
        'weeks': [weekJson('2026-09-29', '2026-10-05', 7, 0, 2)],
      };
      expect(PaymentsChart.fromJson(unknown).hasValues, isTrue);
    });

    test('без данных: as_of, окно, итоги null, недель нет', () {
      final j = {
        ...paymentsJson(),
        'as_of': null,
        'window_from': null,
        'window_to': null,
        'weeks': <Object>[],
        'total_kopecks': null,
        'overdue_kopecks': null,
        'undated_kopecks': null,
      };
      final c = PaymentsChart.fromJson(j);
      expect(c.windowFrom, isNull);
      expect(c.totalKopecks, isNull);
      expect(c.overdueKopecks, isNull);
      expect(c.hasValues, isFalse);
    });

    test('неделя: дней меньше одного, отрицательное число сроков, нет ключа — ApiBadResponse', () {
      expect(
        () => PaymentsChart.fromJson(
          with_(paymentsJson(), 'weeks', [
            weekJson('2026-09-29', '2026-10-05', 0, 1, 0),
          ]),
        ),
        bad,
      );
      expect(
        () => PaymentsChart.fromJson(
          with_(paymentsJson(), 'weeks', [
            weekJson('2026-09-29', '2026-10-05', 7, 1, -1),
          ]),
        ),
        bad,
      );
      expect(
        () => PaymentsChart.fromJson(
          with_(paymentsJson(), 'weeks', [
            without(weekJson('2026-09-29', '2026-10-05', 7, 1, 0), 'to'),
          ]),
        ),
        bad,
      );
      expect(
        () => PaymentsChart.fromJson(without(paymentsJson(), 'undated_count')),
        bad,
      );
    });
  });

  test(
    'каждый образец разбирается своим типом, чужим — нет (метрика сверяется)',
    () {
      expect(() => BalanceChart.fromJson(chartJsonFor('payments_30d')), bad);
      expect(() => PaymentsChart.fromJson(chartJsonFor('balance')), bad);
      expect(
        () => AgingChart.fromJson(chartJsonFor('expenses_by_category')),
        bad,
      );
      expect(
        () => ExpensesChart.fromJson(chartJsonFor('receivables_aging')),
        bad,
      );
      expect(() => CashflowChart.fromJson(chartJsonFor('balance')), bad);
    },
  );

  group('receivables_debtors: список должников корзины', () {
    // правит первую строку списка в копии образца
    void patchItem(
      Map<String, Object?> m,
      void Function(Map<String, Object?>) f,
    ) {
      final items = m['items']! as List;
      final item = Map<String, Object?>.of(items[0] as Map<String, Object?>);
      f(item);
      items[0] = item;
    }

    test('шесть известных корзин, закрытый список', () {
      expect(agingBucketKeys, [
        'current',
        'overdue_1_30',
        'overdue_31_60',
        'overdue_60_plus',
        'no_due_date',
        'unknown',
      ]);
    });

    test('образец сервера: шапка, строки, срок и просрочка', () {
      final c = DebtorsChart.fromJson(debtorsJson('current'));
      expect(c.bucket, 'current');
      expect(c.asOf, CalendarDate(2026, 9, 29));
      expect(c.totalKopecks, 88000000);
      expect(c.debtsCount, 2);
      expect(c.debtorsCount, 2);
      expect(c.isEmpty, isFalse);
      expect(c.more, isNull);
      expect(c.items.first.name, 'ООО «Меридиан»');
      expect(c.items.first.amountKopecks, 46000000);
      expect(c.items.first.dueDate, CalendarDate(2026, 10, 10));
      expect(c.items.first.daysOverdue, 0);
      expect(c.summaryText, isNotEmpty);
      expect(c.speechText, isNotEmpty);
    });

    test('пустая корзина: нет долгов, строк и остатка', () {
      final c = DebtorsChart.fromJson(debtorsJson('no_due_date'));
      expect(c.isEmpty, isTrue);
      expect(c.items, isEmpty);
      expect(c.more, isNull);
      expect(c.totalKopecks, 0);
    });

    test('корзина без срока: срок и просрочка null вместе', () {
      final json = debtorsJson('no_due_date')
        ..['total_kopecks'] = 500
        ..['debts_count'] = 1
        ..['debtors_count'] = 1
        ..['items'] = [
          {
            'name': 'Без срока',
            'amount_kopecks': 500,
            'due_date': null,
            'days_overdue': null,
          },
        ];
      final d = DebtorsChart.fromJson(json).items.single;
      expect(d.dueDate, isNull);
      expect(d.daysOverdue, isNull);
    });

    test('«ещё»: остаток разбирается, строки и остаток дают итог', () {
      final json = debtorsJson('current')
        ..['total_kopecks'] = 88000000 + 700
        ..['debtors_count'] = 5
        ..['more'] = {'count': 3, 'amount_kopecks': 700};
      final c = DebtorsChart.fromJson(json);
      expect(c.more, const DebtorsMore(count: 3, amountKopecks: 700));
    });

    test('нарушения контракта — ApiBadResponse', () {
      Map<String, Object?> j() => debtorsJson('current');
      for (final (name, mutate)
          in <(String, void Function(Map<String, Object?>))>[
            ('чужая метрика', (m) => m['metric'] = 'receivables_aging'),
            ('нет корзины', (m) => m.remove('bucket')),
            ('корзина не из списка', (m) => m['bucket'] = 'overdue'),
            ('корзина другого регистра', (m) => m['bucket'] = 'CURRENT'),
            ('нет итога', (m) => m.remove('total_kopecks')),
            ('итог не число', (m) => m['total_kopecks'] = '88'),
            ('нет числа долгов', (m) => m.remove('debts_count')),
            ('нет числа должников', (m) => m.remove('debtors_count')),
            ('нет ключа more', (m) => m.remove('more')),
            ('more не объект', (m) => m['more'] = 5),
            (
              'more с нулём должников',
              (m) => m['more'] = {'count': 0, 'amount_kopecks': 0},
            ),
            ('строки и итог не сходятся', (m) => m['total_kopecks'] = 1),
            ('должники и строки не сходятся', (m) => m['debtors_count'] = 9),
            ('нет items', (m) => m.remove('items')),
            ('пустое имя', (m) => patchItem(m, (i) => i['name'] = '  ')),
            ('имя не строка', (m) => patchItem(m, (i) => i['name'] = 7)),
            ('нет due_date', (m) => patchItem(m, (i) => i.remove('due_date'))),
            (
              'нет days_overdue',
              (m) => patchItem(m, (i) => i.remove('days_overdue')),
            ),
            (
              'просрочка без срока',
              (m) => patchItem(m, (i) => i['due_date'] = null),
            ),
            (
              'отрицательная просрочка',
              (m) => patchItem(m, (i) => i['days_overdue'] = -1),
            ),
            (
              'сумма строки не число',
              (m) => patchItem(m, (i) => i['amount_kopecks'] = '1'),
            ),
            (
              'битая дата срока',
              (m) => patchItem(m, (i) => i['due_date'] = '2026-13-01'),
            ),
            ('пустой summary_text', (m) => m['summary_text'] = ''),
            ('пустой speech_text', (m) => m['speech_text'] = ' '),
          ]) {
        final m = j();
        mutate(m);
        expect(() => DebtorsChart.fromJson(m), bad, reason: name);
      }
    });
  });
}
