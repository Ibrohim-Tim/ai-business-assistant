import 'package:app/features/control/data/control_models.dart' show Importance;
import 'package:app/features/messages/data/messages_api.dart';
import 'package:app/features/messages/data/messages_models.dart';
import 'package:app/features/tax/data/tax_api.dart';
import 'package:app/features/tax/data/tax_models.dart';
import 'package:mocktail/mocktail.dart';

class _TaxApi extends Mock implements TaxApi {}

class _MessagesApi extends Mock implements MessagesApi {}

// Название не пишется строкой целиком: охрана `brand_name_guard_test` запрещает старое имя продукта в коде и тестах.
const taxDisclaimer =
    'Оценка по данным учёта. Ставки и состав принимаемых расходов подтверждает бухгалтер.';

/// Сообщения «К проверке у бухгалтера» в порядке показа: первые три сразу, остальные по «Ещё 2».
const taxMessageTexts = [
  'Платежи без категории на 50\u00a0000\u00a0₽ не приняты в расходы.',
  'Ставка 5% и минимальный налог 1% взяты из профиля клиента, региональная ставка не проверялась.',
  'Закупка товара принята в расходы целиком; по правилам УСН товары принимаются, когда проданы, поэтому при товаре на остатке расходы могут быть завышены.',
  'Убытки прошлых лет и перенос убытка не учтены.',
  'Авансы по УСН в учёте не выделены: аванс за квартал считается как разница налога нарастающим итогом, при условии что прежние авансы уплачены.',
];

ScreenMessages taxMessages({required bool all}) => ScreenMessages(
  items: [
    for (var i = 0; i < (all ? taxMessageTexts.length : 3); i++)
      ScreenMessage(
        id: 'tax.$i',
        key: 'tax.$i||year',
        importance: i == 0 ? Importance.attention : Importance.info,
        text: taxMessageTexts[i],
      ),
  ],
  more: all ? 0 : taxMessageTexts.length - 3,
);

const taxPaidNote =
    'Авансы по УСН в учёте не выделены: платёж идёт единым налоговым платежом. Аванс за период — оценка.';

Map<String, Object?> _quarter(
  String key,
  String label,
  String status,
  int income,
  int accepted,
  int tax,
  int min,
  int inc, {
  bool minApplies = false,
}) => {
  'key': key,
  'label': label,
  'status': status,
  'income_kopecks': income,
  'accepted_kopecks': accepted,
  'base_kopecks': income - accepted,
  'tax_kopecks': tax,
  'min_tax_kopecks': min,
  'to_pay_kopecks': tax > min ? tax : min,
  'increment_kopecks': inc,
  'min_applies': minApplies,
};

/// Выдуманные цифры: доходы 5 000 000 ₽ за год, принято 1 600 000 ₽, налог 170 000 ₽ (5% от базы 3 400 000 ₽).
/// Варианты ответа «Налогов»: [future] — 9 месяцев и год ещё не начались (данные в начале года), [minApplies] — у полугодия минимальный налог больше
/// расчётного, [noExtra] — доплаты к 25 марта нет.
Map<String, Object?> taxOverviewJson({
  bool empty = false,
  bool future = false,
  bool minApplies = false,
  bool noExtra = false,
  bool income = false,
  bool overpaid = false,
}) {
  final json = _overviewBase(empty: empty);
  if (empty) return json;
  if (income) _toIncomeRegime(json);
  final quarters = (json['quarters']! as List<Object?>)
      .cast<Map<String, Object?>>();
  if (future) {
    for (final q in quarters.skip(2)) {
      q['status'] = 'future';
      q['increment_kopecks'] = 0;
    }
  }
  if (minApplies) quarters[1]['min_applies'] = true;
  if (noExtra) json['year_extra_kopecks'] = 0;
  if (overpaid) {
    // прежние авансы больше налога: у 9 месяцев и года аванс ноль, излишек 40 000 ₽ и 35 000 ₽
    quarters[2]['increment_kopecks'] = 0;
    quarters[2]['overpaid_kopecks'] = 4000000;
    quarters[3]['increment_kopecks'] = 0;
    quarters[3]['overpaid_kopecks'] = 3500000;
    json['year_extra_kopecks'] = 0;
    json['year_overpaid_kopecks'] = 3500000;
  }
  return json;
}

/// Режим «доходы» с ставкой 1%: расходы налог не уменьшают, минимального налога нет; налог 1% от доходов нарастающим итогом.
void _toIncomeRegime(Map<String, Object?> json) {
  json['profile'] = {'regime': 'usn_income', 'rate_bps': 100, 'min_tax_bps': 0};
  var prev = 0;
  for (final q
      in (json['quarters']! as List<Object?>).cast<Map<String, Object?>>()) {
    final tax = (q['income_kopecks']! as int) ~/ 100;
    q['accepted_kopecks'] = 0;
    q['base_kopecks'] = q['income_kopecks'];
    q['tax_kopecks'] = tax;
    q['min_tax_kopecks'] = 0;
    q['to_pay_kopecks'] = tax;
    q['increment_kopecks'] = tax - prev;
    q['min_applies'] = false;
    prev = tax;
  }
  json['year_estimate_kopecks'] = prev;
  json['year_min_tax_applies'] = false;
  json['year_extra_kopecks'] = prev - 4500000;
}

Map<String, Object?> _overviewBase({bool empty = false}) => empty
    ? {
        'as_of': null,
        'year': 0,
        'profile': {
          'regime': 'usn_income_expense',
          'rate_bps': 500,
          'min_tax_bps': 100,
        },
        'quarters': <Object?>[],
        'year_estimate_kopecks': 0,
        'year_min_tax_applies': false,
        'year_extra_kopecks': 0,
        'year_due_date': '2027-03-25',
        'paid_note': taxPaidNote,
        'disclaimer': taxDisclaimer,
        'message': 'Данных пока нет',
      }
    : {
        'as_of': '2026-12-14',
        'year': 2026,
        'profile': {
          'regime': 'usn_income_expense',
          'rate_bps': 500,
          'min_tax_bps': 100,
        },
        'next_payment': {
          'title': 'Единый налоговый платёж',
          'due_date': '2026-12-28',
          'amount_kopecks': 4209100,
          'amount_tag': 'known',
        },
        'quarters': [
          _quarter(
            'q1',
            '1 квартал',
            'closed',
            100000000,
            70000000,
            1500000,
            1000000,
            1500000,
          ),
          _quarter(
            'h1',
            'Полугодие',
            'closed',
            300000000,
            130000000,
            8500000,
            3000000,
            7000000,
          ),
          _quarter(
            'm9',
            '9 месяцев',
            'closed',
            450000000,
            140000000,
            15500000,
            4500000,
            7000000,
          ),
          _quarter(
            'year',
            'Год',
            'partial',
            500000000,
            160000000,
            17000000,
            5000000,
            1500000,
          ),
        ],
        'year_estimate_kopecks': 17000000,
        'year_min_tax_applies': false,
        'year_extra_kopecks': 1500000,
        'year_due_date': '2027-03-25',
        'paid_note': taxPaidNote,
        'disclaimer': taxDisclaimer,
      };

Map<String, Object?> taxUsnJson(
  String period, {
  bool minApplies = false,
  bool noExcluded = false,
  bool noReview = false,
  bool income = false,
  bool overpaid = false,
  bool vat = false,
  int? toPay,
}) {
  final q =
      (taxOverviewJson(income: income, overpaid: overpaid)['quarters']!
              as List<Object?>)
          .cast<Map<String, Object?>>()
          .firstWhere((m) => m['key'] == period);
  return {
    'as_of': '2026-12-14',
    'regime': income ? 'usn_income' : 'usn_income_expense',
    'period': period,
    'label': q['label'],
    'year': 2026,
    'from': '2026-01-01',
    'to': const {
      'q1': '2026-03-31',
      'h1': '2026-06-30',
      'm9': '2026-09-30',
      'year': '2026-12-31',
    }[period],
    'partial': q['status'] == 'partial',
    'income_kopecks': q['income_kopecks'],
    // у плательщика НДС: доход без НДС, поступления с НДС и сам НДС (6% от дохода базы, цифры выдуманные)
    'income_with_vat_kopecks': vat
        ? (q['income_kopecks']! as int) + 600000
        : q['income_kopecks'],
    'vat_in_income_kopecks': vat ? 600000 : 0,
    'expenses_kopecks': income
        ? 160000000
        : (q['accepted_kopecks']! as int) + 12000000,
    'accepted_kopecks': q['accepted_kopecks'],
    'base_kopecks': q['base_kopecks'],
    'tax_kopecks': q['tax_kopecks'],
    'min_tax_kopecks': q['min_tax_kopecks'],
    'to_pay_kopecks': toPay ?? q['to_pay_kopecks'],
    'min_applies': minApplies,
    'increment_kopecks': q['increment_kopecks'],
    'overpaid_kopecks': q['overpaid_kopecks'] ?? 0,
    'paid_note': taxPaidNote,
    'included': income
        ? <Object?>[]
        : [
            {
              'category': 'Закупка товара',
              'amount_kopecks': (q['accepted_kopecks']! as int) - 30000000,
            },
            {'category': 'Аренда', 'amount_kopecks': 30000000},
          ],
    'excluded': noExcluded
        ? <Object?>[]
        : [
            {'category': 'Основные средства', 'amount_kopecks': 7000000},
            if (!noReview)
              {'category': 'Требует проверки', 'amount_kopecks': 5000000},
          ],
    'rate_bps': income ? 100 : 500,
    'min_tax_bps': income ? 0 : 100,
    'disclaimer': taxDisclaimer,
  };
}

Map<String, Object?> _item(
  String title,
  String due,
  String kind,
  int? amount,
  String tag,
  int days,
) => {
  'title': title,
  'due_date': due,
  'kind': kind,
  'amount_kopecks': amount,
  'amount_tag': tag,
  'days_until_due': days,
};

Map<String, Object?> taxCalendarJson(String filter) {
  final all = [
    _item(
      'Уведомление об исчисленных налогах и взносах',
      '2026-12-25',
      'report',
      null,
      'unknown',
      11,
    ),
    _item(
      'Единый налоговый платёж',
      '2026-12-28',
      'payment',
      4209100,
      'known',
      14,
    ),
    _item(
      'Налог по УСН за год и декларация',
      '2027-03-25',
      'payment',
      1500000,
      'estimate',
      101,
    ),
    _item('Аванс по УСН', '2027-04-28', 'payment', null, 'unknown', 135),
  ];
  final items = all
      .where(
        (i) =>
            filter == 'all' ||
            (filter == 'payments') == (i['kind'] == 'payment'),
      )
      .toList();
  return {
    'as_of': '2026-12-14',
    'filter': filter,
    'to': '2027-06-14',
    'items': items,
    'disclaimer': taxDisclaimer,
  };
}

class TaxFixture {
  TaxFixture({
    bool empty = false,
    bool future = false,
    bool minApplies = false,
    bool noExtra = false,
    bool noExcluded = false,
    bool noReview = false,
    bool income = false,
    bool overpaid = false,
    bool vat = false,
    int? toPay,
    void Function(Map<String, Object?> json)? spoilOverview,
  }) {
    when(() => api.overview()).thenAnswer((_) async {
      overviewCalls++;
      final json = taxOverviewJson(
        empty: empty,
        future: future,
        minApplies: minApplies,
        noExtra: noExtra,
        income: income,
        overpaid: overpaid,
      );
      spoilOverview?.call(json);
      return TaxOverview.fromJson(json);
    });
    when(() => api.usn(any())).thenAnswer((call) async {
      final period = call.positionalArguments.single as String;
      periods.add(period);
      return TaxUsn.fromJson(
        taxUsnJson(
          period,
          minApplies: minApplies,
          noExcluded: noExcluded,
          noReview: noReview,
          income: income,
          overpaid: overpaid,
          vat: vat,
          toPay: toPay,
        ),
      );
    });
    when(
      () => messages.screen(
        any(),
        period: any(named: 'period'),
        all: any(named: 'all'),
      ),
    ).thenAnswer((call) async {
      messageCalls.add((
        call.positionalArguments.single as String,
        call.namedArguments[#period] as String?,
        call.namedArguments[#all] as bool,
      ));
      return taxMessages(all: call.namedArguments[#all] as bool);
    });
    when(() => api.calendar(any())).thenAnswer((call) async {
      final filter = call.positionalArguments.single as String;
      filters.add(filter);
      return TaxCalendar.fromJson(taxCalendarJson(filter));
    });
  }

  final TaxApi api = _TaxApi();
  final MessagesApi messages = _MessagesApi();
  final messageCalls = <(String, String?, bool)>[];
  int overviewCalls = 0;
  final periods = <String>[];
  final filters = <String>[];
}
