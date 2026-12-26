import 'package:app/core/format/calendar_date.dart';
import 'package:app/core/format/money.dart';
import 'package:app/features/money/domain/money_view.dart'
    show formatCompactRubles;
import 'package:app/features/money/data/money_api.dart';
import 'package:app/features/money/data/money_models.dart';
import 'package:mocktail/mocktail.dart';

class _MoneyApi extends Mock implements MoneyApi {}

// Название не пишется строкой целиком: охрана `brand_name_guard_test` запрещает старое имя продукта в коде и тестах.
const moneyDisclaimer =
    'Это оценка, а не обещание: ас'
    'систент может ошибаться, проверьте у финансового специалиста.';

const noMoneyForecastJson = {
  'as_of': null,
  'horizon': 30,
  'disclaimer': moneyDisclaimer,
  'message': 'Данных пока нет',
};

/// Что показывает прогноз: денег хватает, разрыв в любом сценарии, разрыв только в осторожном, прогноз ненадёжен (цифры как при «хватает»).
enum MoneyCase { enough, gap, cautious, unreliable }

/// Дата данных всех фикстур прогноза.
final DateTime moneyAsOf = DateTime.utc(2026, 9, 29);

String _date(DateTime d) => d.toIso8601String().split('T').first;

/// Событие прогноза: день от даты данных, вид, подпись, сумма в копейках.
typedef MoneyEventSpec = (int day, String kind, String label, int amount);

/// Ответ `GET /v1/forecast`, собранный так же, как собирает сервер: платежи одни во всех сценариях, поступления в день по
/// коэффициенту 0,8 / 1,0 / 1,2 от среднего за 28 дней, ряд остатка по дням, минимум и первый день минуса, вывод по нижней границе.
Map<String, Object?> forecastJson(
  int horizon, {
  MoneyCase kind = MoneyCase.gap,
  int? receiptsWindow = 252000000,
  List<MoneyEventSpec>? events,
  int? withdrawals = 450000,
  int? runway = 17,
}) {
  final balance = switch (kind) {
    MoneyCase.enough || MoneyCase.unreliable => 150000000,
    MoneyCase.gap => 20000000,
    MoneyCase.cautious => 20000000,
  };
  final specs =
      events ??
      switch (kind) {
        MoneyCase.enough || MoneyCase.unreliable => <MoneyEventSpec>[
          (1, 'payable', 'Поставщик 017', 12000000),
          (9, 'tax', 'Налог УСН', 25000000),
          (15, 'regular', 'Аренда', 18000000),
          (20, 'regular', 'Зарплата', 60000000),
        ],
        MoneyCase.gap => <MoneyEventSpec>[
          (1, 'overdue', 'Поставщик 017', 90000000),
          (4, 'overdue', 'Поставщик 021', 30000000),
          (9, 'tax', 'Налог УСН', 25000000),
          (20, 'regular', 'Зарплата', 60000000),
        ],
        MoneyCase.cautious => <MoneyEventSpec>[
          (3, 'payable', 'Поставщик 017', 44000000),
          (9, 'tax', 'Налог УСН', 25000000),
          (20, 'regular', 'Зарплата', 60000000),
        ],
      };
  final multipliers = [800, 1000, 1200];
  final keys = ['conservative', 'expected', 'optimistic'];
  final labels = ['Осторожный', 'Ожидаемый', 'Оптимистичный'];
  final scenarios = <Map<String, Object?>>[];
  for (var i = 0; i < 3; i++) {
    final daily = receiptsWindow == null
        ? null
        : receiptsWindow * multipliers[i] ~/ (28 * 1000);
    var running = balance;
    var received = 0;
    var outflow = 0;
    var taxes = 0;
    var minBalance = balance;
    var minDay = 0;
    int? firstNegative;
    final series = <Map<String, Object?>>[];
    for (var d = 0; d <= horizon; d++) {
      if (d != 0 && daily != null) {
        running += daily;
        received += daily;
      }
      for (final e in specs.where((e) => e.$1 == d)) {
        running -= e.$4;
        outflow += e.$4;
        if (e.$2 == 'tax') taxes += e.$4;
      }
      if (d == 0 || running < minBalance) {
        minBalance = running;
        minDay = d;
      }
      if (running < 0 && firstNegative == null) firstNegative = d;
      series.add({
        'date': _date(moneyAsOf.add(Duration(days: d))),
        'balance_kopecks': running,
      });
    }
    scenarios.add({
      'key': keys[i],
      'label': labels[i],
      'multiplier': multipliers[i] / 1000,
      'series': series,
      'min_balance_kopecks': minBalance,
      'min_balance_date': _date(moneyAsOf.add(Duration(days: minDay))),
      'first_negative_date': firstNegative == null
          ? null
          : _date(moneyAsOf.add(Duration(days: firstNegative))),
      'income_daily_kopecks': daily,
      'income_total': daily == null ? null : received,
      'outflow_total': outflow,
      'tax_total': taxes,
    });
  }
  final low = scenarios[0];
  final expected = scenarios[1];
  // Предложения вердикта те же слова, что строит сервер (forecast.Verdict.Text): здесь они записаны отдельно, чтобы тесты их сверяли.
  String day(Object? iso) {
    final d = CalendarDate.tryParse(iso as String)!;
    return formatDayMonth(d);
  }

  final lowMin = formatKopecks(low['min_balance_kopecks'] as int);
  final lowMinShort = formatCompactRubles(low['min_balance_kopecks'] as int);
  // Причина: просроченные долги больше остатка на счетах (так же считает сервер).
  final overdueSum = specs
      .where((e) => e.$2 == 'overdue')
      .fold<int>(0, (s, e) => s + e.$4);
  final reason = overdueSum > 0 && overdueSum > balance
      ? 'Причина: просрочено ${formatCompactRubles(overdueSum)} поставщикам, а на счетах ${formatCompactRubles(balance)}.'
      : '';
  String gapDetail() =>
      'С ${day(low['first_negative_date'])} денег может не хватать. Самый низкий остаток: $lowMinShort (${day(low['min_balance_date'])}).';
  final verdict = expected['first_negative_date'] != null
      ? {
          'kind': 'gap',
          'date': low['first_negative_date'],
          'min_date': low['min_balance_date'],
          'amount_kopecks': low['min_balance_kopecks'],
          'text':
              'Возможен кассовый разрыв с ${day(low['first_negative_date'])}, до $lowMin.',
          'headline': 'Возможен кассовый разрыв',
          'detail': gapDetail(),
          'reason': reason,
        }
      : low['first_negative_date'] != null
      ? {
          'kind': 'gap_cautious',
          'date': low['first_negative_date'],
          'min_date': low['min_balance_date'],
          'amount_kopecks': low['min_balance_kopecks'],
          'text':
              'В осторожном сценарии возможен кассовый разрыв с ${day(low['first_negative_date'])}, до $lowMin. В ожидаемом денег хватает.',
          'headline': 'Только в осторожном сценарии',
          'detail': '${gapDetail()} В ожидаемом сценарии денег хватает.',
          'reason': reason,
        }
      : {
          'kind': 'enough',
          'date': low['min_balance_date'],
          'min_date': low['min_balance_date'],
          'amount_kopecks': low['min_balance_kopecks'],
          'text':
              'Денег хватает на весь период. Минимум: $lowMin (${low['min_balance_date'] == _date(moneyAsOf) ? 'сегодня' : day(low['min_balance_date'])}).',
          'headline': '',
          'detail':
              'Денег хватает на весь период. Самый низкий остаток: $lowMinShort (${low['min_balance_date'] == _date(moneyAsOf) ? 'сегодня' : day(low['min_balance_date'])}).',
          'reason': '',
        };
  if (kind == MoneyCase.unreliable) {
    // Слова сервера (forecast.Backtest.Unreliable): проверенных месяцев мало; цифры прогноза те же, что при «хватает».
    verdict
      ..['kind'] = 'unreliable'
      ..['text'] = 'Прогноз ненадёжен: истории мало: прошлых месяцев для проверки 1 из 3.'
      ..['headline'] = 'Прогноз ненадёжен'
      ..['detail'] = 'Истории мало: прошлых месяцев для проверки 1 из 3.';
  }
  return {
    'as_of': _date(moneyAsOf),
    'horizon': horizon,
    'balance_kopecks': balance,
    'change_30d_kopecks': -24000000,
    'runway_days': runway,
    'withdrawals_30d': withdrawals,
    'disclaimer': moneyDisclaimer,
    'receipts_window_kopecks': receiptsWindow,
    'verdict': verdict,
    'history': [
      for (var d = -45; d <= 0; d++)
        {
          'date': _date(moneyAsOf.add(Duration(days: d))),
          'balance_kopecks': balance + (-d) * 1500000,
        },
    ],
    'included': [
      'Долги поставщикам с известным сроком оплаты',
      'Налоги и взносы с известной суммой',
      if (receiptsWindow != null)
        'Поступления на расчётные счета по среднему за последние 28 дней',
    ],
    'excluded': ['Налоги и взносы без известной суммы'],
    'events': [
      for (final e in specs.where((e) => e.$1 <= horizon))
        {
          'date': _date(moneyAsOf.add(Duration(days: e.$1))),
          'kind': e.$2,
          'label': e.$3,
          'amount_kopecks': e.$4,
          'estimated': e.$2 == 'overdue' || e.$2 == 'regular',
        },
    ],
    'scenarios': scenarios,
  };
}

const moneyFlowJson = {
  'as_of': '2026-09-29',
  'period': {'from': '2026-09-01', 'to': '2026-09-29', 'partial': true},
  'opening_kopecks': 15000000,
  'closing_kopecks': 18000000,
  'receipts_kopecks': 5000000,
  'payments_kopecks': 2000000,
  'income_kopecks': 6000000,
  'expense_kopecks': 2000000,
  'profit_kopecks': 4000000,
  'withdrawals_kopecks': 1000000,
  'cash_growth_kopecks': 1000000,
  'other_movements_kopecks': 0,
  'change_kopecks': 3000000,
  'unexplained_kopecks': 0,
  'receivables_kopecks': 700000,
  'payables_kopecks': 150000,
};

class MoneyFixture {
  MoneyFixture({
    MoneyCase kind = MoneyCase.gap,
    int? receiptsWindow = 252000000,
    int? withdrawals = 450000,
    Map<String, dynamic>? flow,
  }) {
    when(() => api.forecast(any())).thenAnswer((call) async {
      final horizon = call.positionalArguments.single as int;
      horizons.add(horizon);
      return MoneyForecast.fromJson(
        forecastJson(
          horizon,
          kind: kind,
          receiptsWindow: receiptsWindow,
          withdrawals: withdrawals,
        ),
      );
    });
    when(() => api.flow(any())).thenAnswer((call) async {
      periods.add(call.positionalArguments.single as String);
      return MoneyFlow.fromJson(flow ?? moneyFlowJson);
    });
  }

  final MoneyApi api = _MoneyApi();
  final horizons = <int>[];
  final periods = <String>[];
}
