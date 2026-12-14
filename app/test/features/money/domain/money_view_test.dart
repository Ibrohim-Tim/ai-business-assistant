import 'package:app/core/format/calendar_date.dart';
import 'package:app/features/money/data/money_models.dart';
import 'package:app/features/money/domain/money_view.dart';
import 'package:flutter_test/flutter_test.dart';

const nb = '\u{A0}';
const minus = '\u{2212}';

ForecastVerdict verdict(
  String kind,
  CalendarDate date,
  int amount,
) => ForecastVerdict.fromJson({
  'kind': kind,
  'date':
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
  'amount_kopecks': amount,
  'text': 'Предложение.',
});

ForecastEvent event(
  String date,
  String label,
  int amount, {
  String kind = 'payable',
  bool estimated = false,
}) => ForecastEvent.fromJson({
  'date': date,
  'kind': kind,
  'label': label,
  'amount_kopecks': amount,
  'estimated': estimated,
});

void main() {
  group('пояснение между прибылью и остатком называет только то, что есть', () {
    const base =
        'Прибыль — это доходы минус расходы по учёту. Остаток — деньги на счетах.';
    test('нет движений: только определения', () {
      expect(profitBridgeText(), base);
      expect(profitBridgeText(withdrawals: 0, cash: 0, other: 0), base);
    });
    test('по одному', () {
      expect(
        profitBridgeText(withdrawals: 5),
        '$base Между ними стоят выплаты собственнику.',
      );
      expect(
        profitBridgeText(cash: -3),
        '$base Между ними стоят деньги в кассе.',
      );
      expect(
        profitBridgeText(other: 1),
        '$base Между ними стоят прочие движения денег (займы, взносы, основные средства).',
      );
    });
    test('два и три через «и» и запятую', () {
      expect(
        profitBridgeText(withdrawals: 1, cash: 1),
        '$base Между ними стоят выплаты собственнику и деньги в кассе.',
      );
      expect(
        profitBridgeText(withdrawals: 1, cash: 1, other: 1),
        '$base Между ними стоят выплаты собственнику, деньги в кассе и прочие движения денег (займы, взносы, основные средства).',
      );
    });
  });

  final today = CalendarDate(2026, 9, 29);

  group('суммы без ложной точности', () {
    test('целые рубли: копейки округляются от нуля, минус настоящий', () {
      expect(formatWholeRubles(138158060), '1${nb}381${nb}581$nb₽');
      expect(formatWholeRubles(-1126450), '$minus${'11'}${nb}265$nb₽');
      expect(formatWholeRubles(49), '0$nb₽');
      expect(formatWholeRubles(50), '1$nb₽');
      expect(formatWholeRubles(-49), '0$nb₽');
      expect(formatWholeRubles(-50), '$minus${'1'}$nb₽');
    });

    test(
      'сокращение: миллионы с двумя знаками, тысячи без знаков, мелкое целыми',
      () {
        expect(formatCompactRubles(138158060), '1,38$nbмлн$nb₽');
        expect(formatCompactRubles(240730220), '2,41$nbмлн$nb₽');
        expect(formatCompactRubles(-150000000), '$minus${'1'},50$nbмлн$nb₽');
        expect(formatCompactRubles(38000000), '380$nbтыс.$nb₽');
        expect(formatCompactRubles(999999), '10${nb}000$nb₽');
        expect(formatCompactRubles(100000000), '1,00$nbмлн$nb₽');
      },
    );

    test('диапазон: у каждой границы своя единица и свой знак рубля', () {
      expect(
        formatCompactRange(138158060, 240730220),
        'От 1,38$nbмлн$nb₽ до 2,41$nbмлн$nb₽',
      );
      expect(
        formatCompactRange(38000000, 240730220),
        'От 380$nbтыс.$nb₽ до 2,41$nbмлн$nb₽',
      );
      expect(formatCompactRange(500, 500), '5$nb₽');
    });
  });

  group('даты', () {
    test('короткая подпись и разность дней через границу месяца и года', () {
      expect(formatShortDate(CalendarDate(2026, 10, 29)), '29$nbокт');
      expect(formatShortDate(CalendarDate(2026, 5, 3)), '3$nbмая');
      expect(
        daysBetween(CalendarDate(2026, 9, 29), CalendarDate(2026, 10, 29)),
        30,
      );
      expect(
        daysBetween(CalendarDate(2026, 12, 25), CalendarDate(2027, 1, 5)),
        11,
      );
      expect(
        daysBetween(CalendarDate(2026, 10, 3), CalendarDate(2026, 9, 29)),
        -4,
      );
      expect(addDays(CalendarDate(2026, 12, 25), 10), CalendarDate(2027, 1, 4));
    });
  });

  group('тревога по виду вердикта', () {
    test('разрыв и разрыв только в осторожном сценарии — тревога, «хватает» и незнакомый вид — нет', () {
      expect(verdictIsGap(verdict('gap', today, -1)), isTrue);
      expect(verdictIsGap(verdict('gap_cautious', today, -1)), isTrue);
      expect(verdictIsGap(verdict('enough', today, 1)), isFalse);
      expect(verdictIsGap(verdict('новый_вид', today, 1)), isFalse);
    });

    test('предложение вердикта берётся с сервера как есть', () {
      final v = ForecastVerdict.fromJson({
        'kind': 'gap',
        'date': '2026-10-07',
        'amount_kopecks': -1126450,
        'text': 'Любое предложение сервера.',
      });
      expect(v.text, 'Любое предложение сервера.');
    });
  });

  group('склонение дней запаса', () {
    test('1, 2–4, 5–20, 21, 111, 112', () {
      String d(int n) => runwayDaysText(n);
      expect(d(1), '1$nbдень');
      expect(d(2), '2$nbдня');
      expect(d(4), '4$nbдня');
      expect(d(5), '5$nbдней');
      expect(d(11), '11$nbдней');
      expect(d(14), '14$nbдней');
      expect(d(21), '21$nbдень');
      expect(d(111), '111$nbдней');
      expect(d(112), '112$nbдней');
      expect(d(0), '0$nbдней');
    });
  });

  group('самые крупные события для подписей на графике', () {
    final events = [
      event('2026-10-09', 'Налог', 2500),
      event('2026-10-01', 'Поставщик А', 9000),
      event('2026-10-20', 'Зарплата', 6000, kind: 'regular', estimated: true),
      event('2026-10-04', 'Поставщик Б', 9000),
    ];

    test('по убыванию суммы, затем по дате; результат в порядке дат', () {
      final top = largestEvents(events, 2);
      expect(top.map((e) => e.label), ['Поставщик А', 'Поставщик Б']);
      expect(largestEvents(events, 3).map((e) => e.label), [
        'Поставщик А',
        'Поставщик Б',
        'Зарплата',
      ]);
    });

    test('меньше событий, чем просят: все; пусто — пусто', () {
      expect(largestEvents(events, 10), hasLength(4));
      expect(largestEvents(const [], 2), isEmpty);
    });

    test('пометки видов', () {
      expect(
        eventKindNote(
          event('2026-10-01', 'A', 1, kind: 'overdue', estimated: true),
        ),
        'Просрочено, срок оплаты оценён',
      );
      expect(eventKindNote(event('2026-10-01', 'A', 1, kind: 'tax')), 'Налог');
      expect(
        eventKindNote(
          event('2026-10-01', 'A', 1, kind: 'tax', estimated: true),
        ),
        'Налог, сумма оценена',
      );
      expect(
        eventKindNote(
          event('2026-10-01', 'A', 1, kind: 'regular', estimated: true),
        ),
        'Оценка по среднему за три месяца',
      );
      expect(eventKindNote(event('2026-10-01', 'A', 1)), 'Известный платёж');
      expect(
        eventKindNote(event('2026-10-01', 'A', 1, estimated: true)),
        'Срок оплаты принят по умолчанию',
      );
    });
  });
}
