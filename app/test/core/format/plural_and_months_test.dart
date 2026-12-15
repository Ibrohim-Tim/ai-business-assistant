import 'package:app/app/masked_text.dart';
import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/format/money.dart';
import 'package:app/core/format/plural.dart';
import 'package:app/features/auth/domain/pin_attempts.dart';
import 'package:app/features/charts/ui/charts_messages.dart';
import 'package:app/features/control/ui/control_messages.dart';
import 'package:app/features/deadlines/ui/deadlines_messages.dart';
import 'package:app/features/debts/ui/debts_messages.dart';
import 'package:app/features/expenses/ui/expenses_messages.dart';
import 'package:app/features/money/domain/money_view.dart';
import 'package:app/features/settings/ui/settings_messages.dart';
import 'package:app/features/stores/ui/stores_screens.dart' show monthTick;
import 'package:app/features/tax/domain/calendar_view.dart' show shortDate;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// Склонения и месяцы после сведения копий в одну функцию (аудит А6). Ожидаемые строки выписаны вручную, а не взяты из pluralRu:
// тест, считающий по той же функции, потерянной формы не заметит.

const _day = {
  1: 'день',
  2: 'дня',
  4: 'дня',
  5: 'дней',
  11: 'дней',
  12: 'дней',
  14: 'дней',
  20: 'дней',
  21: 'день',
  22: 'дня',
  25: 'дней',
  101: 'день',
  111: 'дней',
  112: 'дней',
  121: 'день',
};

void main() {
  test('дни: каждое место склонения даёт ту же форму', () {
    _day.forEach((n, w) {
      expect(termDaysLabel(n), '$n $w', reason: 'termDaysLabel $n');
      expect(daysText(n), '$n $w', reason: 'daysText $n');
      expect(runwayDaysText(n), '$n\u{A0}$w', reason: 'runwayDaysText $n');
      expect(daysUntilText(n), 'через $n $w', reason: 'daysUntilText $n');
      expect(debtorDaysText(n), '$n $w', reason: 'debtorDaysText $n');
    });
  });

  test('сегодня и ноль дней', () {
    expect(daysUntilText(0), 'сегодня');
    expect(termDaysLabel(0), '0 дней');
    expect(daysText(0), '0 дней');
  });

  test('контрагенты, попытки, секунды, платежи, замечания', () {
    const cp = {
      1: 'контрагент',
      3: 'контрагента',
      5: 'контрагентов',
      11: 'контрагентов',
      21: 'контрагент',
      22: 'контрагента',
    };
    cp.forEach((n, w) => expect(counterpartiesText(n), '$n $w'));
    const att = {
      1: 'попытка',
      2: 'попытки',
      5: 'попыток',
      11: 'попыток',
      21: 'попытка',
      22: 'попытки',
      25: 'попыток',
      111: 'попыток',
    };
    att.forEach((n, w) => expect(pinAttemptsWord(n), w, reason: '$n'));
    const sec = {1: 'секунду', 3: 'секунды', 5: 'секунд', 21: 'секунду'};
    sec.forEach((n, w) => expect(pinSecondsWord(n), w, reason: '$n'));
    expect(reviewCountText(1, 100).startsWith('1 платёж на'), isTrue);
    expect(reviewCountText(2, 100).startsWith('2 платежа на'), isTrue);
    expect(reviewCountText(5, 100).startsWith('5 платежей на'), isTrue);
    expect(reviewCountText(11, 100).startsWith('11 платежей на'), isTrue);
    const notes = {
      1: '1 важное замечание к учёту',
      2: '2 важных замечания к учёту',
      5: '5 важных замечаний к учёту',
      11: '11 важных замечаний к учёту',
      21: '21 важное замечание к учёту',
    };
    notes.forEach((n, t) => expect(summaryCardText(n), t));
  });

  test('«Ещё N …» склоняется по числу', () {
    expect(morePayments(1), 'Ещё 1 платёж');
    expect(morePayments(3), 'Ещё 3 платежа');
    expect(morePayments(24), 'Ещё 24 платежа');
    expect(morePayments(11), 'Ещё 11 платежей');
    expect(moreDeadlines(2), 'Ещё 2 срока');
  });

  test('месяцы: краткий родительный пишет «мая», именительный «май»', () {
    const genitive = [
      'янв',
      'фев',
      'мар',
      'апр',
      'мая',
      'июн',
      'июл',
      'авг',
      'сен',
      'окт',
      'ноя',
      'дек',
    ];
    for (var m = 1; m <= 12; m++) {
      expect(monthShortGenitive(m), genitive[m - 1], reason: 'месяц $m');
      expect(
        monthShortNominative(m),
        m == 5 ? 'май' : genitive[m - 1],
        reason: 'месяц $m',
      );
    }
    expect(monthGenitive(5), 'мая');
    expect(monthGenitive(12), 'декабря');
    expect(monthShort(CalendarDate(2026, 5, 1)), 'май');
    expect(shortDateMay(), '28 мая');
  });

  test('подпись месяца столбца: номер вне 1–12 прижимается к краю', () {
    expect(monthTick('2026-01'), 'янв 26');
    expect(monthTick('2026-05'), 'мая 26');
    expect(monthTick('2026-12'), 'дек 26');
    expect(monthTick('2026-13'), 'дек 26');
    expect(monthTick('2026-00'), 'янв 26');
    expect(monthTick('2026'), '2026');
  });

  test('порядок дат: sortKey растёт с датой, в том числе через границы', () {
    final dates = [
      CalendarDate(2025, 12, 31),
      CalendarDate(2026, 1, 1),
      CalendarDate(2026, 1, 31),
      CalendarDate(2026, 2, 1),
      CalendarDate(2026, 12, 1),
    ];
    for (var i = 1; i < dates.length; i++) {
      expect(dates[i].sortKey, greaterThan(dates[i - 1].sortKey));
    }
    expect(CalendarDate(2026, 3, 4).sortKey, 20260304);
  });

  test('daysBetween одна: из core и через money_view', () {
    expect(
      daysBetween(CalendarDate(2026, 12, 31), CalendarDate(2027, 1, 2)),
      2,
    );
    expect(
      daysBetween(CalendarDate(2026, 3, 1), CalendarDate(2026, 2, 28)),
      -1,
    );
  });

  testWidgets('maskedRubles: целые рубли и «•••» при скрытии', (tester) async {
    late BuildContext shown;
    late BuildContext hidden;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            AmountMaskScope(
              hidden: false,
              child: Builder(
                builder: (c) {
                  shown = c;
                  return const SizedBox();
                },
              ),
            ),
            AmountMaskScope(
              hidden: true,
              child: Builder(
                builder: (c) {
                  hidden = c;
                  return const SizedBox();
                },
              ),
            ),
          ],
        ),
      ),
    );
    expect(shown.maskedRubles(138158149), formatWholeRubles(138158149));
    expect(shown.maskedRubles(138158149), '1\u{A0}381\u{A0}581\u{A0}₽');
    expect(
      shown.maskedRubles(-1126450),
      '−'
      '11\u{A0}265\u{A0}₽',
    );
    expect(hidden.maskedRubles(138158149), isNot(contains('381')));
    expect(hidden.maskedRubles(138158149), contains('•'));
  });
}

String shortDateMay() => shortDate(CalendarDate(2026, 5, 28));
