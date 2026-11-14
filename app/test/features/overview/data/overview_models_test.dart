import 'dart:convert';

import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/network/api_error.dart';
import 'package:app/features/overview/data/overview_models.dart';
import 'package:flutter_test/flutter_test.dart';

final nbsp = String.fromCharCode(0xA0);

// Фикстуры собраны из структур и тестов бэкенда, а не из ТЗ:
//  - DailyInsightResponse (handlers/assistant.go): поля, null в as_of, списки как [];
//  - TestDailyInsightResponseShape и TestDailyInsightSameMeaningSameWordingOwnNumbers: примеры ответов;
//  - insights.StatusText: точные тексты «всё стабильно», «не проверялось», «данных пока нет»;
//  - reports.BalanceReport (reports/balance.go): as_of, balance_kopecks, change_30d_kopecks, history.
Map<String, dynamic> flag({
  String variant = 'alert',
  List<Object?> notes = const [],
  String? asOf = '2026-09-29',
}) => {
  'status': 'flag',
  'variant': variant,
  'rule': 'receivable_overdue',
  'tone': 'alarm',
  'main':
      'Дебитор Первый не платит уже 100$nbspдней — просрочено 640$nbspтыс.$nbsp₽.',
  'source': 'template',
  'notes': notes,
  'others': <String>[],
  'as_of': asOf,
};

Map<String, dynamic> allClear({String variant = 'calm'}) => {
  'status': 'all_clear',
  'variant': variant,
  'rule': '',
  'tone': '',
  'main': 'Всё стабильно: ничего тревожного не найдено.',
  'source': 'template',
  'notes': <String>[],
  'others': <String>[],
  'as_of': '2026-09-29',
};

Map<String, dynamic> inconclusive({String variant = 'info'}) => {
  'status': 'inconclusive',
  'variant': variant,
  'rule': '',
  'tone': '',
  'main': 'Из проверенного ничего тревожного не найдено. Не проверялось: динамика прибыли, изменения расходов.',
  'source': 'template',
  'notes': <String>[],
  'others': <String>[],
  'as_of': '2026-09-29',
};

Map<String, dynamic> noData() => {
  'status': 'no_data',
  'variant': 'info',
  'rule': '',
  'tone': '',
  'main': 'Данных пока нет: синхронизация ещё не прошла.',
  'source': 'template',
  'notes': <String>[],
  'others': <String>[],
  'as_of': null,
};

Map<String, dynamic> without(Map<String, dynamic> json, String key) =>
    Map.of(json)..remove(key);

Map<String, dynamic> with_(Map<String, dynamic> json, String key, Object? v) =>
    Map.of(json)..[key] = v;

Matcher get badResponse => throwsA(isA<ApiBadResponse>());

void main() {
  group('InsightCard: разбор', () {
    test('flag: оформление alert, текст дословно, дата по компонентам', () {
      final card = InsightCard.fromJson(flag());
      expect(card.status, InsightStatus.flag);
      expect(card.variant, InsightVariant.alert);
      expect(
        card.main,
        'Дебитор Первый не платит уже 100$nbspдней — просрочено 640$nbspтыс.$nbsp₽.',
      );
      expect(card.notes, isEmpty);
      expect(card.asOf, CalendarDate(2026, 9, 29));
      expect(card.isEmpty, isFalse);
      expect(card.isFullyChecked, isFalse);
    });

    test('flag с оговорками: notes сохраняются по порядку', () {
      final card = InsightCard.fromJson(
        flag(
          notes: [
            'Это прогноз, а не факт.',
            'Долги без срока оплаты не входят.',
          ],
        ),
      );
      expect(card.notes, [
        'Это прогноз, а не факт.',
        'Долги без срока оплаты не входят.',
      ]);
    });

    test('all_clear: спокойно и проверено всё', () {
      final card = InsightCard.fromJson(allClear());
      expect(card.status, InsightStatus.allClear);
      expect(card.variant, InsightVariant.calm);
      expect(card.isFullyChecked, isTrue);
    });

    test('inconclusive: не «всё хорошо» — нейтральное оформление, проверено не всё', () {
      final card = InsightCard.fromJson(inconclusive());
      expect(card.status, InsightStatus.inconclusive);
      expect(card.variant, InsightVariant.info);
      expect(card.isFullyChecked, isFalse);
      expect(
        card.main,
        contains('Не проверялось: динамика прибыли, изменения расходов.'),
      );
    });

    test('inconclusive не становится спокойным, даже если сервер прислал variant calm', () {
      final card = InsightCard.fromJson(inconclusive(variant: 'calm'));
      expect(card.variant, InsightVariant.info);
      expect(card.isFullyChecked, isFalse);
    });

    test('all_clear с variant не calm не выдаётся за спокойное', () {
      expect(
        InsightCard.fromJson(allClear(variant: 'info')).variant,
        InsightVariant.info,
      );
      expect(
        InsightCard.fromJson(allClear(variant: 'что-то новое')).variant,
        InsightVariant.info,
      );
    });

    // Правило оформления: flag — всегда alert; variant=alert от сервера — alert при любом status;
    // calm — только all_clear И variant=calm; остальное info.
    group('оформление по status и variant', () {
      Map<String, dynamic> of(String status, String variant) => with_(
        with_(status == 'no_data' ? noData() : allClear(), 'status', status),
        'variant',
        variant,
      );

      const alert = InsightVariant.alert;
      const calm = InsightVariant.calm;
      const info = InsightVariant.info;

      final matrix = <String, Map<String, InsightVariant>>{
        'flag': {'alert': alert, 'calm': alert, 'info': alert, 'новое': alert},
        'all_clear': {
          'alert': alert,
          'calm': calm,
          'info': info,
          'новое': info,
        },
        'inconclusive': {
          'alert': alert,
          'calm': info,
          'info': info,
          'новое': info,
        },
        'status_из_будущего': {
          'alert': alert,
          'calm': info,
          'info': info,
          'новое': info,
        },
        'no_data': {'alert': alert, 'calm': info, 'info': info, 'новое': info},
      };
      matrix.forEach((status, byVariant) {
        byVariant.forEach((variant, expected) {
          test('$status + $variant → ${expected.name}', () {
            expect(InsightCard.fromJson(of(status, variant)).variant, expected);
          });
        });
      });

      test('alert от сервера не делает карточку «проверенной»', () {
        final card = InsightCard.fromJson(of('inconclusive', 'alert'));
        expect(card.variant, alert);
        expect(card.isFullyChecked, isFalse);
      });
    });

    test('flag всегда alert: отклонение не занижается', () {
      for (final v in ['calm', 'info', 'что-то новое']) {
        expect(
          InsightCard.fromJson(flag(variant: v)).variant,
          InsightVariant.alert,
          reason: v,
        );
      }
    });

    test('no_data: пусто, даты нет, оформление info', () {
      final card = InsightCard.fromJson(noData());
      expect(card.status, InsightStatus.noData);
      expect(card.isEmpty, isTrue);
      expect(card.asOf, isNull);
      expect(card.variant, InsightVariant.info);
      expect(card.isFullyChecked, isFalse);
      expect(card.main, 'Данных пока нет: синхронизация ещё не прошла.');
    });

    test('неизвестный status: нейтрально, не пусто и не «проверено всё»', () {
      final card = InsightCard.fromJson(
        with_(allClear(), 'status', 'status_из_будущего'),
      );
      expect(card.status, InsightStatus.unknown);
      expect(card.variant, InsightVariant.info);
      expect(card.isEmpty, isFalse);
      expect(card.isFullyChecked, isFalse);
    });

    test(
      'неизвестный status с as_of null не считается ошибкой согласованности',
      () {
        final card = InsightCard.fromJson(
          with_(noData(), 'status', 'status_из_будущего'),
        );
        expect(card.status, InsightStatus.unknown);
        // «Пусто» — только известный no_data; неизвестный статус без даты пустым не объявляется.
        expect(card.isEmpty, isFalse);
      },
    );

    test('showsAsEmpty: пустое состояние только у no_data без тревоги и остальных флагов', () {
      InsightCard parse(Map<String, dynamic> json) =>
          InsightCard.fromJson(json);
      final noDate = <String, dynamic>{'as_of': null};
      // Только no_data без тревоги и без others.
      expect(parse(noData()).showsAsEmpty, isTrue);
      // Тревога сервера пустым состоянием не становится, даже без даты.
      expect(parse(with_(noData(), 'variant', 'alert')).showsAsEmpty, isFalse);
      // Остальное без даты (flag, inconclusive, неизвестный status) — карточка без даты, а не пусто.
      for (final json in [
        flag(),
        inconclusive(),
        with_(allClear(), 'status', 'status_из_будущего'),
      ]) {
        expect(
          parse({...json, ...noDate}).showsAsEmpty,
          isFalse,
          reason: '${json['status']}',
        );
      }
      // С датой — карточка.
      expect(parse(flag()).showsAsEmpty, isFalse);
      expect(parse(allClear()).showsAsEmpty, isFalse);
    });

    test('лишние поля (rule, tone, source, новые) не мешают', () {
      final json = Map.of(flag())..['новое_поле'] = {'a': 1};
      final card = InsightCard.fromJson(json);
      expect(card.status, InsightStatus.flag);
      expect(card.othersUnreadable, isFalse);
    });

    group('others', () {
      Map<String, dynamic> withOthers(Object? value) =>
          with_(flag(), 'others', value);

      test('тексты дословно и в порядке сервера, ошибки нет', () {
        final card = InsightCard.fromJson(
          withOthers(['Второе.', 'Первое.', 'Второе.']),
        );
        expect(card.others, ['Второе.', 'Первое.', 'Второе.']);
        expect(card.othersUnreadable, isFalse);
      });

      test('пустой список: ничего нет, читаемо', () {
        final card = InsightCard.fromJson(withOthers(<String>[]));
        expect(card.others, isEmpty);
        expect(card.othersUnreadable, isFalse);
      });

      test('пустые и пробельные строки отбрасываются без следа', () {
        final card = InsightCard.fromJson(withOthers(['', '  ', 'Текст.']));
        expect(card.others, ['Текст.']);
        expect(card.othersUnreadable, isFalse);
      });

      for (final bad in <Object?>[
        1,
        null,
        {'a': 1},
        ['вложенный'],
        true,
      ]) {
        test(
          'элемент $bad не строка: остальное читается, нечитаемое отмечено, карточка жива',
          () {
            final card = InsightCard.fromJson(
              withOthers(['До.', bad, 'После.']),
            );
            expect(card.others, ['До.', 'После.']);
            expect(card.othersUnreadable, isTrue);
            // Главная тревога на месте: битый others её не роняет.
            expect(card.status, InsightStatus.flag);
            expect(card.variant, InsightVariant.alert);
            expect(card.main, contains('Дебитор Первый'));
          },
        );
      }

      test('ключа нет, null или не список: нечитаемо, а не ошибка', () {
        for (final json in [
          without(flag(), 'others'),
          withOthers(null),
          withOthers('строка'),
          withOthers({'a': 'b'}),
        ]) {
          final card = InsightCard.fromJson(json);
          expect(card.others, isEmpty, reason: '$json');
          expect(card.othersUnreadable, isTrue, reason: '$json');
          expect(card.variant, InsightVariant.alert);
        }
      });

      test('others нельзя изменить снаружи', () {
        final card = InsightCard.fromJson(withOthers(['Текст.']));
        expect(() => card.others.add('x'), throwsUnsupportedError);
      });

      test('карточки, отличающиеся только others или только othersUnreadable, не равны', () {
        final base = InsightCard.fromJson(withOthers(<String>[]));
        expect(InsightCard.fromJson(withOthers(['А.'])), isNot(base));
        expect(
          InsightCard.fromJson(withOthers(['А.'])),
          isNot(InsightCard.fromJson(withOthers(['Б.']))),
        );
        expect(InsightCard.fromJson(withOthers([1])), isNot(base));
        expect(
          InsightCard.fromJson(withOthers(['А.'])),
          InsightCard.fromJson(withOthers(['А.'])),
        );
      });

      test('непустой или нечитаемый others не даёт пустого состояния даже без даты и тревоги', () {
        expect(InsightCard.fromJson(noData()).showsAsEmpty, isTrue);
        expect(
          InsightCard.fromJson(with_(noData(), 'others', ['Текст.']))
              .showsAsEmpty,
          isFalse,
        );
        expect(
          InsightCard.fromJson(with_(noData(), 'others', [1])).showsAsEmpty,
          isFalse,
        );
        expect(
          InsightCard.fromJson(without(noData(), 'others')).showsAsEmpty,
          isFalse,
        );
      });
    });

    test('пустые и пробельные элементы notes отбрасываются', () {
      final card = InsightCard.fromJson(flag(notes: ['', '  ', 'Оговорка.']));
      expect(card.notes, ['Оговорка.']);
    });

    test('notes нельзя изменить снаружи', () {
      final card = InsightCard.fromJson(flag(notes: ['Оговорка.']));
      expect(() => card.notes.add('x'), throwsUnsupportedError);
    });
  });

  group('InsightCard: даты as_of по компонентам', () {
    for (final entry in {
      '2026-09-29': (2026, 9, 29),
      '2026-09-30': (2026, 9, 30),
      '2026-12-31': (2026, 12, 31),
      '2027-01-01': (2027, 1, 1),
      '2024-02-29': (2024, 2, 29),
    }.entries) {
      test(entry.key, () {
        final (y, m, d) = entry.value;
        expect(
          InsightCard.fromJson(flag(asOf: entry.key)).asOf,
          CalendarDate(y, m, d),
        );
      });
    }
  });

  group('InsightCard: повреждённый ответ → ApiBadResponse', () {
    final base = flag();

    for (final key in ['status', 'variant', 'main', 'notes', 'as_of']) {
      test('нет ключа $key', () {
        expect(() => InsightCard.fromJson(without(base, key)), badResponse);
      });
    }

    for (final key in ['status', 'variant', 'main']) {
      test('$key не строка', () {
        expect(() => InsightCard.fromJson(with_(base, key, 5)), badResponse);
        expect(() => InsightCard.fromJson(with_(base, key, null)), badResponse);
      });
    }

    test('пустой или пробельный main', () {
      expect(() => InsightCard.fromJson(with_(base, 'main', '')), badResponse);
      expect(
        () => InsightCard.fromJson(with_(base, 'main', '  \n')),
        badResponse,
      );
    });

    test('notes не список или с не-строкой', () {
      expect(
        () => InsightCard.fromJson(with_(base, 'notes', 'текст')),
        badResponse,
      );
      expect(
        () => InsightCard.fromJson(with_(base, 'notes', null)),
        badResponse,
      );
      expect(
        () => InsightCard.fromJson(with_(base, 'notes', ['ок', 5])),
        badResponse,
      );
      expect(
        () => InsightCard.fromJson(with_(base, 'notes', [null])),
        badResponse,
      );
    });

    test('as_of не строка или не дата', () {
      for (final bad in [
        20260929,
        true,
        '',
        '2026-02-30',
        '2026-13-01',
        '2026-9-29',
        '2026-09-29T00:00:00Z',
        '29.09.2026',
      ]) {
        expect(
          () => InsightCard.fromJson(with_(base, 'as_of', bad)),
          badResponse,
          reason: '$bad',
        );
      }
    });

    test('no_data без ключа as_of или с неверной датой — повреждённый ответ, а не «данных нет»', () {
      expect(
        () => InsightCard.fromJson(without(noData(), 'as_of')),
        badResponse,
      );
      for (final bad in ['2026-02-30', 'вчера', '2026-09-29T00:00:00Z', '']) {
        expect(
          () => InsightCard.fromJson(with_(noData(), 'as_of', bad)),
          badResponse,
          reason: bad,
        );
      }
    });

    test('no_data с датой и данные без даты — несогласованный ответ', () {
      expect(
        () => InsightCard.fromJson(with_(noData(), 'as_of', '2026-09-29')),
        badResponse,
      );
      // Спокойное «всё в порядке» без даты — повреждённый ответ.
      expect(
        () => InsightCard.fromJson(with_(allClear(), 'as_of', null)),
        badResponse,
      );
    });

    // Тревогу и остальные флаги нельзя прятать из-за отсутствующей даты: карточка показывается без неё.
    test('flag, inconclusive и неизвестный status без даты принимаются', () {
      final unknown = with_(allClear(), 'status', 'status_из_будущего');
      for (final json in [flag(), inconclusive(), unknown]) {
        final card = InsightCard.fromJson(with_(json, 'as_of', null));
        expect(card.asOf, isNull, reason: '${json['status']}');
        expect(card.main, json['main'], reason: '${json['status']}');
      }
      expect(
        InsightCard.fromJson(with_(flag(), 'as_of', null)).variant,
        InsightVariant.alert,
      );
      expect(
        InsightCard.fromJson(
          with_(with_(flag(), 'as_of', null), 'others', ['Ещё.']),
        ).others,
        ['Ещё.'],
      );
    });
  });

  group('BalanceSummary: разбор', () {
    Map<String, dynamic> balance({
      Object? asOf = '2026-09-29',
      Object? kopecks = 150012345,
      Object? change = 2500000,
      bool includeChange = true,
    }) => {
      'as_of': asOf,
      'balance_kopecks': kopecks,
      if (includeChange) 'change_30d_kopecks': change,
      'history': [
        {'date': '2026-09-28', 'balance_kopecks': 149000000},
        {'date': '2026-09-29', 'balance_kopecks': 150012345},
      ],
    };

    Map<String, dynamic> decoded(String raw) =>
        jsonDecode(raw) as Map<String, dynamic>;

    test('остаток, изменение и дата', () {
      final b = BalanceSummary.fromJson(balance());
      expect(b.hasData, isTrue);
      expect(b.asOf, CalendarDate(2026, 9, 29));
      expect(b.balanceKopecks, 150012345);
      expect(b.change30dKopecks, 2500000);
    });

    test('отрицательные остаток и изменение', () {
      final b = BalanceSummary.fromJson(
        balance(kopecks: -50000, change: -1200000),
      );
      expect(b.balanceKopecks, -50000);
      expect(b.change30dKopecks, -1200000);
    });

    test('change_30d_kopecks null: снимка 30 дней назад нет', () {
      expect(
        BalanceSummary.fromJson(balance(change: null)).change30dKopecks,
        isNull,
      );
    });

    test(
      'change_30d_kopecks отсутствует — то же, что null (поле допускает null)',
      () {
        expect(
          BalanceSummary.fromJson(balance(includeChange: false))
              .change30dKopecks,
          isNull,
        );
      },
    );

    test(
      'нулевой остаток при наличии данных — это данные, а не их отсутствие',
      () {
        final zero = BalanceSummary.fromJson(balance(kopecks: 0, change: null));
        expect(zero.hasData, isTrue);
        expect(zero.balanceKopecks, 0);
        expect(zero, isNot(const BalanceSummary.noData()));
      },
    );

    test(
      'нет данных: as_of null, остаток 0 → суммы null, «0 ₽» показать нечем',
      () {
        final b = BalanceSummary.fromJson(
          balance(asOf: null, kopecks: 0, change: null),
        );
        expect(b.hasData, isFalse);
        expect(b.asOf, isNull);
        expect(b.balanceKopecks, isNull);
        expect(b.change30dKopecks, isNull);
        expect(b, const BalanceSummary.noData());
      },
    );

    test('история не разбирается и не мешает, даже если в ней мусор', () {
      final json = Map.of(balance())..['history'] = 'не список';
      expect(BalanceSummary.fromJson(json).balanceKopecks, 150012345);
    });

    test('суммы только целые: 100.0 и 1.5 из JSON отвергаются', () {
      expect(
        () => BalanceSummary.fromJson(
          decoded(
            '{"as_of":"2026-09-29","balance_kopecks":100.0,"change_30d_kopecks":null}',
          ),
        ),
        badResponse,
      );
      expect(
        () => BalanceSummary.fromJson(
          decoded(
            '{"as_of":"2026-09-29","balance_kopecks":1,"change_30d_kopecks":1.5}',
          ),
        ),
        badResponse,
      );
      expect(
        BalanceSummary.fromJson(
          decoded(
            '{"as_of":"2026-09-29","balance_kopecks":100,"change_30d_kopecks":null}',
          ),
        ).balanceKopecks,
        100,
      );
    });

    test('ошибки: нет as_of, остаток не число, строка вместо числа', () {
      expect(
        () => BalanceSummary.fromJson(without(balance(), 'as_of')),
        badResponse,
      );
      expect(
        () => BalanceSummary.fromJson(without(balance(), 'balance_kopecks')),
        badResponse,
      );
      expect(
        () => BalanceSummary.fromJson(balance(kopecks: '100')),
        badResponse,
      );
      expect(
        () => BalanceSummary.fromJson(balance(kopecks: null)),
        badResponse,
      );
      expect(() => BalanceSummary.fromJson(balance(change: '5')), badResponse);
      expect(
        () => BalanceSummary.fromJson(balance(asOf: '2026-02-30')),
        badResponse,
      );
      expect(
        () => BalanceSummary.fromJson(balance(asOf: 20260929)),
        badResponse,
      );
    });

    test('остаток 0 без ключа as_of или с неверной датой — повреждённый ответ, а не «данных нет»', () {
      final zero = balance(asOf: null, kopecks: 0, change: null);
      expect(
        () => BalanceSummary.fromJson(without(zero, 'as_of')),
        badResponse,
      );
      for (final bad in ['2026-02-30', 'вчера', '2026-09-29T00:00:00Z', '']) {
        expect(
          () => BalanceSummary.fromJson(with_(zero, 'as_of', bad)),
          badResponse,
          reason: bad,
        );
      }
    });

    test(
      'нет даты, но остаток или изменение не пустые — несогласованный ответ',
      () {
        expect(
          () => BalanceSummary.fromJson(
            balance(asOf: null, kopecks: 5, change: null),
          ),
          badResponse,
        );
        expect(
          () => BalanceSummary.fromJson(
            balance(asOf: null, kopecks: 0, change: 100),
          ),
          badResponse,
        );
      },
    );
  });

  group('правило карточки (rule): закрытый список и «неизвестное»', () {
    // значения записаны отдельно от кода: список бэкенда (insights/flag.go) и ТЗ, раздел «Эндпойнты → /assistant/daily-insight»
    const wire = {
      'receivable_overdue': InsightRule.receivableOverdue,
      'cash_gap_30d': InsightRule.cashGap30d,
      'runway': InsightRule.runway,
      'profit_decline': InsightRule.profitDecline,
      'category_change': InsightRule.categoryChange,
      'seasonal_outlook': InsightRule.seasonalOutlook,
    };

    for (final entry in wire.entries) {
      test('«${entry.key}» разбирается', () {
        final json = flag()..['rule'] = entry.key;
        expect(InsightCard.fromJson(json).rule, entry.value);
      });
    }

    test('значения enum и ответа взаимно однозначны', () {
      expect(
        {for (final r in InsightRule.values) r.wire}.length,
        InsightRule.values.length,
      );
      expect(InsightRule.values.length, wire.length + 1);
    });

    for (final unknown in <Object?>[
      '',
      'Runway',
      ' runway',
      'runway ',
      'cash_gap',
      'new_rule_from_server',
      null,
      7,
      true,
      ['runway'],
      {'rule': 'runway'},
    ]) {
      test(
        'незнакомое значение ${jsonEncode(unknown)} — unknown, карточка не ломается',
        () {
          final json = flag()..['rule'] = unknown;
          final card = InsightCard.fromJson(json);
          expect(card.rule, InsightRule.unknown);
          expect(card.status, InsightStatus.flag);
          expect(card.variant, InsightVariant.alert);
        },
      );
    }

    test('ключа rule нет — unknown, карточка не ломается', () {
      final json = flag()..remove('rule');
      final card = InsightCard.fromJson(json);
      expect(card.rule, InsightRule.unknown);
      expect(card.main, isNotEmpty);
    });

    test('карточка, собранная без правила, имеет правило unknown', () {
      const c = InsightCard(
        status: InsightStatus.flag,
        variant: InsightVariant.alert,
        main: 'Текст.',
        notes: [],
        asOf: null,
      );
      expect(c.rule, InsightRule.unknown);
    });

    test('правило входит в сравнение карточек', () {
      final a = InsightCard.fromJson(flag()..['rule'] = 'runway');
      final b = InsightCard.fromJson(flag()..['rule'] = 'cash_gap_30d');
      expect(a == b, isFalse);
      expect(a, InsightCard.fromJson(flag()..['rule'] = 'runway'));
    });
  });
}
