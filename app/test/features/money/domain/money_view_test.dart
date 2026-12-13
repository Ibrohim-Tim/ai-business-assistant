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

  group('вердикт одной фразой', () {
    test('денег хватает: минимум и день, «сегодня» словом', () {
      expect(
        verdictText(
          verdict('enough', CalendarDate(2026, 10, 4), 138158060),
          today,
        ),
        'Денег хватает на весь период. Минимум: 1${nb}381${nb}581$nb₽ (4$nbоктября).',
      );
      expect(
        verdictText(verdict('enough', today, 100000), today),
        'Денег хватает на весь период. Минимум: 1${nb}000$nb₽ (сегодня).',
      );
    });

    test('разрыв: дата первого минуса и низшая точка', () {
      final v = verdict('gap', CalendarDate(2026, 10, 7), -1126450);
      expect(
        verdictText(v, today),
        'Возможен кассовый разрыв с 7$nbоктября, до $minus${'11'}${nb}265$nb₽.',
      );
      expect(verdictIsGap(v), isTrue);
    });

    test('разрыв только в осторожном сценарии назван так, ожидаемый сценарий упомянут', () {
      final v = verdict('gap_cautious', CalendarDate(2026, 10, 7), -240000);
      expect(
        verdictText(v, today),
        'В осторожном сценарии возможен кассовый разрыв с 7$nbоктября, до $minus${'2'}${nb}400$nb₽. В ожидаемом денег хватает.',
      );
      expect(verdictIsGap(v), isTrue);
    });

    test('незнакомый вид: вывода не придумывается и тревоги нет', () {
      final v = verdict('новый_вид', today, 1);
      expect(verdictText(v, today), 'Вывод по прогнозу недоступен.');
      expect(verdictIsGap(v), isFalse);
      expect(verdictIsGap(verdict('enough', today, 1)), isFalse);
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
